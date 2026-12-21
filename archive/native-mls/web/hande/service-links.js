/**
 * 말풍선의 링크.
 *
 * - 에이전트 · 사람(내 글 포함) 말풍선: 아래 `agentLinkParts` — http·https 주소면 호스트와 상관없이 링크
 *   (에이전트 오너 2026-11-16, 사람 #1033 오너 2026-12-11 「가족끼리 쓰는 채팅」).
 * - 서비스 봇(알림 전용 — 카드 · 번개장터 알림은 문자 · 모르는 판매자 글을 옮긴다): `linkParts` — 허용 호스트의 https 주소만.
 *   v1 기본은 `linkHosts`(인스타그램 + x.com), 릴레이가 미리보기 사이트 목록(v2, #690)을 주면 그 hosts 합집합 + 인스타그램
 *   (preview-sites.js). 목록에 `open: true`(#1162 「open」 확장)가 있으면 호스트 조건만 「평범한 호스트 이름 아무거나」
 *   (`plainHosts` · `isPlainHost`)로 바뀐다. 그 밖의 주소(http, 목록 밖 호스트, 사용자 정보·포트가 붙은 주소)는 글 그대로 둔다.
 * - 미리보기 카드 대상은 말풍선 종류와 상관없이 사이트 목록의 호스트만, open 모드면 첫 링크(preview-sites.js · link-preview.js).
 * iOS `ServiceLinks`·Android `TextLinks` 와 같은 규칙.
 */

/** 사람·서비스 봇 말풍선에서 링크로 바꿀 x.com 계열 호스트(소문자, 정확히 일치, #683). */
export const xHosts = new Set(['x.com', 'www.x.com', 'mobile.x.com', 'twitter.com', 'www.twitter.com', 'mobile.twitter.com']);

/** 서비스 봇 말풍선에만 더하는 인스타그램 호스트(`insta` 봇 새 글 알림). */
export const instagramHosts = new Set(['instagram.com', 'www.instagram.com']);

/**
 * 서비스 봇 말풍선에서 링크로 바꿀 v1 기본 호스트. 인스타그램 + x.com 계열.
 * 미리보기 사이트 목록 v2(#690)가 오면 ui.js 는 preview-sites.js 의 `serviceHosts`(합집합 + 인스타그램)를 넘긴다.
 */
export const linkHosts = new Set([...instagramHosts, ...xHosts]);

/** 평범한 호스트 이름의 라벨 하나: 1–63자 `[a-z0-9-]`, 하이픈으로 시작·끝 없음. */
const PLAIN_LABEL = /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/;

/**
 * 평범한 호스트 이름인가(#1162 「open」 확장 — 릴레이 일반 수집과 같은 조건): 소문자, 1–253자, 점으로 나눈 라벨 2개 이상,
 * 라벨마다 `PLAIN_LABEL`, 마지막 라벨에 글자(a-z)가 하나 이상(IP 숫자 주소 `1.2.3.4` 거절). `localhost`·점 없는 이름·
 * 끝 점(`example.com.`)·`_`·대문자·IPv6 는 거절. 국제화 도메인은 URL 이 바꾼 `xn--…` 모양으로 받는다.
 * @param {unknown} host `URL.hostname`(소문자로 맞춘 값)
 */
export function isPlainHost(host) {
  if (typeof host !== 'string' || host.length < 1 || host.length > 253) return false;
  const labels = host.split('.');
  if (labels.length < 2 || !labels.every((label) => PLAIN_LABEL.test(label))) return false;
  return /[a-z]/.test(labels[labels.length - 1]);
}

/**
 * open 모드(#1162)의 링크 호스트 — 「평범한 호스트 이름 아무거나」. `Set` 자리(`allowedHref`·`linkParts` 의 `hosts`)에 넘긴다
 * (두 함수는 `has` 만 쓴다). https · 사용자 정보/포트 없음 조건은 `allowedHref` 그대로다.
 */
export const plainHosts = Object.freeze({ has: isPlainHost });

const CANDIDATE = /https:\/\/[^\s<>"'`]+/g;
/** 문장부호로 끝나는 주소에서 떼어 낼 꼬리(괄호·마침표 등은 주소가 아니라 문장의 일부일 때가 많다). */
const TRAILING = /[.,!?;:)\]}'"…]+$/u;

/** `https://…` 한 덩어리가 허용 링크면 URL 문자열, 아니면 null. `hosts` 기본은 서비스 봇 집합. */
export function allowedHref(candidate, hosts = linkHosts) {
  let url;
  try {
    url = new URL(candidate);
  } catch {
    return null;
  }
  if (url.protocol !== 'https:' || url.username || url.password || url.port) return null;
  if (!hosts.has(url.hostname.toLowerCase())) return null;
  return url.href;
}

/**
 * 글 → 조각 배열. 문자열은 글 그대로, `{text, href}` 는 링크. 조각을 이으면 원래 글과 같다.
 * @param {string} text
 * @param {{has: (host: string) => boolean}} [hosts] 링크로 바꿀 호스트(기본: 서비스 봇 집합 `linkHosts`, open 모드 `plainHosts`)
 * @returns {Array<string | {text: string, href: string}>}
 */
export function linkParts(text, hosts = linkHosts) {
  const source = String(text ?? '');
  const parts = [];
  let last = 0;
  for (const match of source.matchAll(CANDIDATE)) {
    const raw = match[0];
    const tail = raw.match(TRAILING)?.[0] ?? '';
    const candidate = tail ? raw.slice(0, raw.length - tail.length) : raw;
    const href = allowedHref(candidate, hosts);
    if (!href) continue;
    if (match.index > last) parts.push(source.slice(last, match.index));
    parts.push({ text: candidate, href });
    last = match.index + candidate.length;
  }
  if (last < source.length) parts.push(source.slice(last));
  return parts.length ? parts : [source];
}

// ---- 에이전트 · 사람 말풍선의 링크(에이전트 오너 2026-11-16 「에이전트가 주는 url 은 어떤 주소든 링크로」, 사람 #1033) ----
// 호스트 목록 없이 http·https 주소면 모두 링크(포트 허용 — 노드 내부 주소 `http://100.x.y.z:8080` 같은 것).
// 사용자 정보가 붙은 주소(`https://id@host`)도 링크(오너 2026-11-16 「말 그대로 어떤 주소든」). 막는 것은 다른 스킴
// (javascript:·data: 등 — 후보 정규식이 http(s) 만 잡는다)과 호스트 없는 주소뿐. iOS `ServiceLinks.agentLinks`·Android `TextLinks.agentLinks` 와 같은 규칙.

/** 에이전트 글의 주소 후보. 한국어 글에서 주소를 감싸는 낫표·괄호(「」『』【】〈〉《》（）)에서 끊는다. */
const AGENT_CANDIDATE = /https?:\/\/[^\s<>"'`「」『』【】〈〉《》（）]+/giu;
/** 에이전트 주소 끝에서 떼어 낼 문장부호 — 사람 말풍선 규칙 + 한국어 마침표·쉼표. */
const AGENT_TRAILING = new Set([...'.,!?;:)]}\'"…。、，']);

/** 주소 끝 문장부호를 뗀 길이. `)` 는 주소 안에 짝이 되는 `(` 가 있으면 남긴다(위키백과 `Foo_(bar)`). */
export function trimTrailing(candidate) {
  let end = candidate.length;
  while (end > 0 && AGENT_TRAILING.has(candidate[end - 1])) {
    if (candidate[end - 1] === ')') {
      const head = candidate.slice(0, end);
      if (head.split('(').length >= head.split(')').length) break;
    }
    end -= 1;
  }
  return end;
}

/** 에이전트 글의 `http(s)://…` 한 덩어리가 링크로 열 수 있는 주소면 URL 문자열, 아니면 null(호스트 제한 없음). */
export function agentHref(candidate) {
  let url;
  try {
    url = new URL(candidate);
  } catch {
    return null;
  }
  if (url.protocol !== 'https:' && url.protocol !== 'http:') return null;
  if (!url.hostname) return null;
  return url.href;
}

/**
 * 에이전트 글 → 조각 배열(`linkParts` 와 같은 모양). http·https 주소면 호스트와 상관없이 링크.
 * @param {string} text
 * @returns {Array<string | {text: string, href: string}>}
 */
export function agentLinkParts(text) {
  const source = String(text ?? '');
  const parts = [];
  let last = 0;
  for (const match of source.matchAll(AGENT_CANDIDATE)) {
    const candidate = match[0].slice(0, trimTrailing(match[0]));
    const href = candidate ? agentHref(candidate) : null;
    if (!href) continue;
    if (match.index > last) parts.push(source.slice(last, match.index));
    parts.push({ text: candidate, href });
    last = match.index + candidate.length;
  }
  if (last < source.length) parts.push(source.slice(last));
  return parts.length ? parts : [source];
}
