import test from 'node:test';
import assert from 'node:assert/strict';
import {linkParts, allowedHref, xHosts, linkHosts, agentLinkParts, agentHref, isPlainHost, plainHosts} from '../service-links.js';

const join = (parts) => parts.map((p) => (typeof p === 'string' ? p : p.text)).join('');
const links = (parts) => parts.filter((p) => typeof p !== 'string').map((p) => p.href);

test('허용 호스트의 https 주소만 링크 — 나머지 글은 그대로, 조각을 이으면 원문', () => {
  const text = '• 계정 — 2건\n  - [릴스] "첫 줄" https://www.instagram.com/reel/AbC_1-x/\n  - [게시물] "둘째" https://instagram.com/p/XyZ/';
  const parts = linkParts(text);
  assert.equal(join(parts), text);
  assert.deepEqual(links(parts), ['https://www.instagram.com/reel/AbC_1-x/', 'https://instagram.com/p/XyZ/']);
});

test('문장부호 꼬리는 링크에서 뺀다', () => {
  const parts = linkParts('보기: https://www.instagram.com/p/AAA/). 끝');
  assert.deepEqual(links(parts), ['https://www.instagram.com/p/AAA/']);
  assert.equal(join(parts), '보기: https://www.instagram.com/p/AAA/). 끝');
});

test('http·다른 호스트·비슷한 호스트·사용자 정보·포트는 링크가 아님', () => {
  for (const bad of [
    'http://www.instagram.com/p/A/',
    'https://example.com/p/A/',
    'https://instagram.com.example.com/p/A/',
    'https://evil-instagram.com/p/A/',
    'https://user:pw@www.instagram.com/p/A/',
    'https://www.instagram.com:8443/p/A/',
    'instagram.com/p/A/',
  ]) {
    assert.equal(links(linkParts(`x ${bad} y`)).length, 0, bad);
    assert.equal(join(linkParts(`x ${bad} y`)), `x ${bad} y`);
  }
});

test('allowedHref: 대소문자 호스트는 허용, javascript: 는 거절', () => {
  assert.equal(allowedHref('https://WWW.Instagram.com/p/A/'), 'https://www.instagram.com/p/A/');
  assert.equal(allowedHref('javascript:alert(1)'), null);
  assert.equal(allowedHref('https://'), null);
});

test('링크 없는 글·빈 글', () => {
  assert.deepEqual(linkParts('그냥 글'), ['그냥 글']);
  assert.deepEqual(linkParts(''), ['']);
  assert.deepEqual(linkParts(undefined), ['']);
});

test('x.com 계열(#683): 서비스 봇 집합과 x 집합 모두에서 링크', () => {
  const text = '이거 봐 https://x.com/jack/status/20 그리고 https://twitter.com/i/web/status/1?s=20.';
  for (const hosts of [linkHosts, xHosts]) {
    const parts = linkParts(text, hosts);
    assert.equal(join(parts), text);
    assert.deepEqual(links(parts), ['https://x.com/jack/status/20', 'https://twitter.com/i/web/status/1?s=20']);
  }
  for (const host of ['www.x.com', 'mobile.x.com', 'www.twitter.com', 'mobile.twitter.com']) {
    assert.equal(allowedHref(`https://${host}/a/status/1`, xHosts), `https://${host}/a/status/1`);
  }
});

test('x 집합(사람·에이전트 말풍선)은 인스타그램·비슷한 호스트·http 를 링크로 만들지 않는다', () => {
  for (const bad of [
    'https://www.instagram.com/p/A/',
    'http://x.com/a/status/1',
    'https://x.com.evil.example/a',
    'https://evilx.com/a',
    'https://t.co/abc',
    'https://user@x.com/a',
    'https://x.com:444/a',
  ]) {
    assert.equal(links(linkParts(`보기 ${bad} 끝`, xHosts)).length, 0, bad);
    assert.equal(join(linkParts(`보기 ${bad} 끝`, xHosts)), `보기 ${bad} 끝`);
  }
});

test('기본 호스트 집합은 서비스 봇 집합(기존 호출 그대로)', () => {
  assert.equal(allowedHref('https://www.instagram.com/p/A/'), 'https://www.instagram.com/p/A/');
  assert.equal(allowedHref('https://x.com/a/status/1'), 'https://x.com/a/status/1');
  assert.ok(!xHosts.has('instagram.com'));
});

// ---- 에이전트 말풍선(오너 2026-11-16): 호스트 제한 없이 http·https 주소면 링크. iOS ServiceLinksTests·Android TextLinksTest 와 같은 벡터. ----

test('에이전트: 어떤 호스트든 http·https 주소는 링크 — 포트 허용, 조각을 이으면 원문', () => {
  const text = 'PR https://github.com/jinwon-int/family-messenger/pull/825 · 대시보드 http://100.64.0.1:8080/status 그리고 https://example.org';
  const parts = agentLinkParts(text);
  assert.equal(join(parts), text);
  assert.deepEqual(links(parts), [
    'https://github.com/jinwon-int/family-messenger/pull/825',
    'http://100.64.0.1:8080/status',
    'https://example.org/',
  ]);
});

test('에이전트: 끝 문장부호·한국어 낫표·괄호는 주소에서 뺀다, 짝 있는 괄호는 남긴다', () => {
  const cases = [
    ['확인: https://a.example/x.', 'https://a.example/x'],
    ['(https://a.example/x)', 'https://a.example/x'],
    ['「https://a.example/x」 참고', 'https://a.example/x'],
    ['주소（https://a.example/x）', 'https://a.example/x'],
    ['https://a.example/x。', 'https://a.example/x'],
    ['https://ko.wikipedia.org/wiki/Foo_(bar) 보기', 'https://ko.wikipedia.org/wiki/Foo_(bar)'],
    ['(위키 https://ko.wikipedia.org/wiki/Foo_(bar))', 'https://ko.wikipedia.org/wiki/Foo_(bar)'],
  ];
  for (const [text, href] of cases) {
    const parts = agentLinkParts(text);
    assert.deepEqual(links(parts), [href], text);
    assert.equal(join(parts), text, text);
  }
});

test('에이전트: 다른 스킴·호스트 없는 주소는 글 그대로', () => {
  for (const bad of ['javascript:alert(1)', 'data:text/html,x', 'ftp://a.example/x', 'https://', 'hande-alert://3']) {
    assert.equal(links(agentLinkParts(`보기 ${bad} 끝`)).length, 0, bad);
    assert.equal(join(agentLinkParts(`보기 ${bad} 끝`)), `보기 ${bad} 끝`);
  }
  assert.equal(agentHref('javascript:alert(1)'), null);
  // 사용자 정보가 붙은 주소도 링크(오너 2026-11-16 「말 그대로 어떤 주소든」).
  assert.deepEqual(links(agentLinkParts('보기 https://id@a.example/a 와 https://u:p@b.example/ 끝')), ['https://id@a.example/a', 'https://u:p@b.example/']);
  assert.equal(agentHref('HTTPS://A.Example/X'), 'https://a.example/X');
  assert.deepEqual(agentLinkParts(''), ['']);
  assert.deepEqual(agentLinkParts('주소 없음'), ['주소 없음']);
});

test('사람 말풍선(#1033): 가족이 보낸 글의 http·https 주소는 호스트와 상관없이 링크 — 에이전트 규칙(agentLinkParts) 그대로', () => {
  const text = '이거 봐 https://www.coupang.com/vp/products/123?itemId=4. 그리고 http://192.168.0.10:8123/lovelace 도';
  assert.deepEqual(agentLinkParts(text), [
    '이거 봐 ',
    { text: 'https://www.coupang.com/vp/products/123?itemId=4', href: 'https://www.coupang.com/vp/products/123?itemId=4' },
    '. 그리고 ',
    { text: 'http://192.168.0.10:8123/lovelace', href: 'http://192.168.0.10:8123/lovelace' },
    ' 도',
  ]);
  // 다른 스킴은 사람 말풍선에서도 글 그대로.
  for (const bad of ['javascript:alert(1)', 'data:text/html,hi', 'file:///etc/passwd', 'intent://x#Intent;end']) {
    assert.deepEqual(agentLinkParts(`a ${bad} b`), [`a ${bad} b`], bad);
  }
  // 서비스 봇 규칙(linkParts)은 그대로 — 사이트 목록 밖 호스트는 링크가 아니다.
  assert.deepEqual(linkParts('https://www.coupang.com/vp/products/123'), ['https://www.coupang.com/vp/products/123']);
});

// ---- 「open」 확장(#1162): 평범한 호스트 이름 아무거나. iOS·Android 와 같은 벡터. ----

test('isPlainHost(#1162): 소문자 · 라벨 2개 이상 · 라벨 1–63자 [a-z0-9-] · 마지막 라벨에 글자', () => {
  for (const host of [
    'example.com', 'example.co.kr', 'www.coupang.com', 'n.news.naver.com', 'a.b', 'a-b.example', '1password.com',
    'xn--3e0b707e.kr', 'xn--9n2bp8q.xn--3e0b707e', 'example.xn--p1ai', '1.2.3.a4', 'a.b2',
    `${'a'.repeat(63)}.com`, `${'a.'.repeat(125)}ab`,               // 라벨 63자 · 전체 252자
  ]) {
    assert.equal(isPlainHost(host), true, host);
  }
  for (const host of [
    '1.2.3.4', '127.0.0.1', '10.0.0.1', '100.64.0.1', '192.168.0.10', '8.8.8.8',   // IP 숫자 주소(마지막 라벨에 글자 없음)
    'example.123', 'a.1-2',
    'localhost', 'example', 'com',                                                 // 점 없는 이름
    'a_b.com', 'ex ample.com', '-a.com', 'a-.com', 'a..com', '.a.com', 'a.com.',    // 라벨 규칙 밖 · 빈 라벨 · 끝 점
    'Example.com', 'EXAMPLE.COM',                                                  // 대문자(URL hostname 은 이미 소문자)
    '[::1]', '::1', 'example.com:443', 'user@example.com', '*.example.com',
    '한국.kr', 'ex%41mple.com',
    `${'a'.repeat(64)}.com`,                                                       // 라벨 64자
    `${'a.'.repeat(126)}ab`,                                                       // 254자
    '', null, undefined, 42, ['example.com'],
  ]) {
    assert.equal(isPlainHost(host), false, String(host));
  }
});

test('plainHosts(#1162): linkParts 의 호스트 자리에 넣으면 https · 사용자 정보/포트 없음 · 평범한 호스트 링크는 모두 링크', () => {
  const text = '쿠팡 https://www.coupang.com/vp/products/123?itemId=4. 한국 https://example.co.kr/a 와 https://한국.kr/p (https://github.com/a/b)';
  const parts = linkParts(text, plainHosts);
  assert.equal(join(parts), text);
  assert.deepEqual(links(parts), [
    'https://www.coupang.com/vp/products/123?itemId=4',
    'https://example.co.kr/a',
    'https://xn--3e0b707e.kr/p',                         // 국제화 도메인 → URL 이 바꾼 xn-- 모양
    'https://github.com/a/b',
  ]);
  // 대문자 호스트·443 포트는 URL 이 맞춘 모양으로(기존 allowedHref 규칙 그대로).
  assert.equal(allowedHref('https://WWW.Example.COM/A', plainHosts), 'https://www.example.com/A');
  assert.equal(allowedHref('https://example.com:443/a', plainHosts), 'https://example.com/a');
  for (const bad of [
    'https://1.2.3.4/a', 'https://127.1/a', 'https://0x7f000001/a',   // IP(정규화한 모양도)
    'https://localhost/a', 'https://intranet/a',                       // 점 없는 이름
    'https://a_b.com/a',
    'https://user@example.com/a', 'https://user:pw@example.com/a',     // 사용자 정보
    'https://example.com:8443/a',                                      // 포트
    'http://example.com/a',                                            // http
    'https://[::1]/a', 'https://example.com./a',
  ]) {
    assert.deepEqual(links(linkParts(`보기 ${bad} 끝`, plainHosts)), [], bad);
    assert.equal(join(linkParts(`보기 ${bad} 끝`, plainHosts)), `보기 ${bad} 끝`);
  }
  assert.ok(Object.isFrozen(plainHosts));
});
