/**
 * 링크 미리보기 카드(#683 2단계 「계약 v1」 → #690 「계약 v2」 클라이언트 절) — 순수 모듈(DOM 없음, node:test 로 검증).
 *
 * - `previewTarget(text, links)`: 사람·서비스 봇 말풍선 글에서 카드를 물을 링크 하나, 없으면 null.
 *   `links` 는 preview-sites.js 의 링크 집합이다.
 *   · v2(릴레이가 사이트 목록을 줌): 말풍선의 링크 중 **preview:true 사이트에 속하는 첫 링크**를 그대로(링크의 href) 돌려준다.
 *     경로 규칙 판정은 릴레이의 몫이다(400 bad_url → 카드 없음, 음성 캐시). 링크만 사이트(Threads·Reuters)는 건너뛴다.
 *   · v2 「open」 확장(#1162, 목록의 `open: true`): 말풍선의 **첫 링크**(https · 사용자 정보/포트 없음 · 평범한 호스트 이름
 *     아무거나 — service-links.js `plainHosts`)를 그대로 돌려준다. 등록 사이트인지·일반 수집인지는 릴레이의 몫이고,
 *     실패 처리·캐시·카드 모양은 v2 그대로다.
 *   · 폴백(목록 전·옛 릴레이·실패): 아래 v1 규칙 — **첫 번째 x.com 글(status) 주소**를 정규 URL 로.
 *   1단계 `xHosts`·`linkParts` 규칙(https, 사용자 정보·포트 없음, 호스트 정확히 일치) 위에 경로 규칙을 더한다:
 *   `/{handle}/status/{id}` 또는 `/i/web/status/{id}` (handle = `[A-Za-z0-9_]{1,15}`, id = 숫자 1–25자리).
 *   뒤 경로(`/photo/1` 등)·쿼리·조각은 버린다 — 릴레이 정규화와 같은 모양이라 캐시 키가 맞는다.
 *   에이전트 말풍선을 빼는 것은 부르는 쪽(ui.js)의 몫이다.
 * - `createLinkPreviews({fetch})`: 같은 origin `GET /v2/preview?url=…`(기존 릴레이 요청처럼 `credentials: 'same-origin'` —
 *   Access 쿠키가 실리고 엣지가 JWT 를 붙인다). URL 마다 앱 메모리에 한 번만 묻는다 — 성공·「카드 없음」 둘 다 기억한다.
 *   404(라우트 꺼짐 `-link-preview` off · no_preview)·502·400·401·네트워크 실패·이상한 본문은 전부 조용히 「카드 없음」(null).
 * - 응답의 `image` 는 릴레이 상대 경로 `/v2/preview/image?u=…` 일 때만 받는다(그 밖의 값은 버림). 같은 origin 이라
 *   CSP `img-src 'self'` 안이고, <img> 요청에도 같은 Access 쿠키가 실린다.
 *   받지 못한 사진은 10분 동안 기억해 카드를 사진 없이 그린다(#1179) — 화면은 자주 다시 그려지고, 릴레이는 사진 실패를
 *   기억하지 않아 <img> 를 새로 만들 때마다 그 사이트에 또 묻게 된다.
 * iOS·Android 클라이언트도 같은 규칙(계약 v1 → v2 + open).
 */
import {linkParts, xHosts, plainHosts} from './service-links.js';
import {FALLBACK_LINKS} from './preview-sites.js';

const HANDLE = /^[A-Za-z0-9_]{1,15}$/;
const STATUS_ID = /^[0-9]{1,25}$/;
/** 응답 image 로 받아들이는 릴레이 상대 경로 접두(계약 v1). */
export const IMAGE_PREFIX = '/v2/preview/image?u=';
/** 앱 메모리 캐시 상한(릴레이 캐시와 같은 512개, 오래된 것부터 버림). */
export const MAX_ENTRIES = 512;
/** 받지 못한 카드 사진을 다시 묻기까지(Android 의 사진 실패 기억, 릴레이의 「카드 없음」 기억과 같은 10분). */
export const IMAGE_RETRY_MS = 10 * 60 * 1000;

/**
 * x.com 계열 https 주소 → 정규 글 주소(`https://x.com/{handle}/status/{id}` · `https://x.com/i/web/status/{id}`), 아니면 null.
 * @param {string} href 1단계 `allowedHref(…, xHosts)` 를 통과한 주소(여기서도 다시 확인한다)
 */
export function statusUrl(href) {
  let url;
  try {
    url = new URL(href);
  } catch {
    return null;
  }
  if (url.protocol !== 'https:' || url.username || url.password || url.port) return null;
  if (!xHosts.has(url.hostname.toLowerCase())) return null;
  const segments = url.pathname.split('/').slice(1);
  if (segments[0] === 'i' && segments[1] === 'web' && segments[2] === 'status' && STATUS_ID.test(segments[3] ?? '')) {
    return `https://x.com/i/web/status/${segments[3]}`;
  }
  if (HANDLE.test(segments[0] ?? '') && segments[1] === 'status' && STATUS_ID.test(segments[2] ?? '')) {
    return `https://x.com/${segments[0]}/status/${segments[2]}`;
  }
  return null;
}

/**
 * 말풍선 글에서 미리보기를 물을 링크, 없으면 null.
 * - 폴백(v1): 첫 x.com 글 주소(정규형). x.com 링크라도 글 주소가 아니면(프로필 `https://x.com/name` 등) 건너뛴다.
 * - v2: preview:true 사이트 호스트의 첫 링크(href 그대로). 카드를 누르면 이 주소로 간다(응답 url 은 쓰지 않음).
 * - v2 + open(#1162): 평범한 호스트의 첫 https 링크(href 그대로) — 사이트 목록·preview 값과 상관없이.
 * @param {string} text
 * @param {{mode: string, open?: boolean, hosts: {has: (host: string) => boolean}, previewSiteFor: (host: string) => object|null}} [links] preview-sites.js 링크 집합
 * @returns {string|null}
 */
export function previewTarget(text, links = FALLBACK_LINKS) {
  const v2 = links?.mode === 'v2';
  const open = v2 && links.open === true;
  for (const part of linkParts(text, open ? plainHosts : v2 ? links.hosts : xHosts)) {
    if (typeof part === 'string') continue;
    if (open) return part.href;
    if (!v2) {
      const target = statusUrl(part.href);
      if (target) return target;
      continue;
    }
    let host;
    try { host = new URL(part.href).hostname; } catch { continue; }
    if (links.previewSiteFor(host)) return part.href;
  }
  return null;
}

/** 카드에 작게 보이는 사이트 이름(응답 `site`) 상한. */
export const MAX_SITE_NAME = 40;

/**
 * 릴레이 응답 본문 → 카드 `{url, site, title, description, image}`, 쓸 수 없으면 null. 문자열은 화면에서 텍스트 노드로만 쓴다.
 * `url` 은 응답이 아니라 우리가 물은 링크(target)다. `site` 는 응답의 사이트 이름(v2 `"YouTube"` 등, v1 릴레이도 `"X"`) — 없으면 ''.
 */
export function cardFrom(target, body) {
  if (!body || typeof body !== 'object') return null;
  const text = (value) => (typeof value === 'string' ? value.trim() : '');
  const title = text(body.title);
  const description = text(body.description);
  if (!title && !description) return null;
  const image = typeof body.image === 'string' && body.image.startsWith(IMAGE_PREFIX) && !/[\s\\]/.test(body.image) ? body.image : null;
  const site = text(body.site).replace(/[\u0000-\u001f\u007f-\u009f\u2028\u2029]/g, '').slice(0, MAX_SITE_NAME);
  return {url: target, site, title, description, image};
}

/**
 * @param {object} [deps]
 * @param {typeof fetch} [deps.fetch] 주입용(테스트). 기본은 전역 fetch.
 * @param {number} [deps.maxEntries]
 * @param {() => number} [deps.now] 주입용(테스트). 기본은 Date.now.
 */
export function createLinkPreviews({fetch = (...args) => globalThis.fetch(...args), maxEntries = MAX_ENTRIES, now = () => Date.now()} = {}) {
  /** 정규 URL → 끝난 결과(카드 또는 null). */
  const done = new Map();
  /** 정규 URL → 진행 중 Promise(같은 URL 을 겹쳐 물으면 한 번만 요청). */
  const pending = new Map();
  /** 받지 못한 사진 경로 → 다시 물어도 되는 시각. */
  const deadImages = new Map();

  function remember(map, key, value) {
    map.delete(key);
    map.set(key, value);
    while (map.size > maxEntries) map.delete(map.keys().next().value);
  }

  async function request(target) {
    try {
      const response = await fetch(`/v2/preview?url=${encodeURIComponent(target)}`, {method: 'GET', credentials: 'same-origin'});
      if (!response || response.status !== 200) return null;
      let body = null;
      try { body = await response.json(); } catch (_) { body = null; }
      return cardFrom(target, body);
    } catch (_) {
      return null;   // 네트워크 실패·터널 끊김 — 링크만 둔다(오프라인 표시는 본 폴링의 몫).
    }
  }

  return {
    /** 이미 끝난 결과: 카드 · null(카드 없음) · undefined(아직 모름). 재렌더에서 깜빡임 없이 바로 그리는 데 쓴다. */
    peek(target) {
      return done.has(target) ? done.get(target) : undefined;
    },
    /** 카드 또는 null. 같은 URL 은 한 번만 요청한다(결과가 null 이어도 다시 묻지 않는다). */
    get(target) {
      if (typeof target !== 'string' || !target) return Promise.resolve(null);
      if (done.has(target)) return Promise.resolve(done.get(target));
      const inFlight = pending.get(target);
      if (inFlight) return inFlight;
      const promise = request(target).then((card) => {
        pending.delete(target);
        remember(done, target, card);
        return card;
      });
      pending.set(target, promise);
      return promise;
    },
    /** 카드 사진(`card.image`)을 받지 못했다고 알린다. */
    imageFailed(path) { remember(deadImages, path, now() + IMAGE_RETRY_MS); },
    /** 최근 10분 안에 받지 못한 사진인가 — 그렇다면 카드를 사진 없이 그린다. */
    imageDead(path) { return now() < (deadImages.get(path) ?? 0); },
    get size() { return done.size; },
  };
}
