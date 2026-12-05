// 리디자인 4차-3 결정 1(#954, 방향안 1c): 에이전트의 긴 답 = 보고서 카드. DOM 없는 CI 용 — 순수 함수와 소스 규칙만 본다.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { reportSummary, canShareText, shareText } from '../ui.js';
import { strings } from '../strings.js';

test('reportSummary: 첫 제목, 없으면 첫 글줄 — 서식 기호를 걷어낸 한 줄', () => {
  assert.equal(reportSummary('리뷰를 마쳤습니다.\n\n## #947 카메라 촬영 — 리뷰 결과\n본문'), '#947 카메라 촬영 — 리뷰 결과');
  assert.equal(reportSummary('\n\n**확정 사실**\n- a'), '확정 사실');
  assert.equal(reportSummary('- 첫 항목\n- 둘째'), '첫 항목');
  assert.equal(reportSummary('x'.repeat(200)).length, 120);
});

test('문구: 보고서 · 접기 · 펼치기 · 코드 N줄', () => {
  assert.equal(strings.chat.reportLabel, '보고서');
  assert.equal(strings.chat.reportCollapse, '접기');
  assert.equal(strings.chat.reportExpand, '펼치기');
  assert.equal(strings.chat.reportCode(5), '코드 5줄');
  assert.equal(strings.chat.reportShare, '공유');
});

test('canShareText: Web Share API 가 있을 때만(canShare 가 있으면 글 공유 가능 여부까지)', () => {
  assert.equal(canShareText(undefined), false);
  assert.equal(canShareText({}), false);
  assert.equal(canShareText({ share: async () => {} }), true);
  assert.equal(canShareText({ share: async () => {}, canShare: () => true }), true);
  assert.equal(canShareText({ share: async () => {}, canShare: () => false }), false);
  assert.equal(canShareText({ share: async () => {}, canShare: () => { throw new Error('x'); } }), false);
});

test('shareText: 보냄 · 닫음(아무것도 안 함) · 공유 실패면 복사로 대신', async () => {
  const sent = [];
  const copied = [];
  const copy = async (t) => { copied.push(t); return true; };
  assert.equal(await shareText('본문', { nav: { share: async (d) => { sent.push(d); } }, copy }), 'shared');
  assert.deepEqual(sent, [{ text: '본문' }]);
  const abort = Object.assign(new Error('closed'), { name: 'AbortError' });
  assert.equal(await shareText('본문', { nav: { share: async () => { throw abort; } }, copy }), 'cancelled');
  assert.deepEqual(copied, []);
  const denied = Object.assign(new Error('denied'), { name: 'NotAllowedError' });
  assert.equal(await shareText('본문', { nav: { share: async () => { throw denied; } }, copy }), 'copied');
  assert.deepEqual(copied, ['본문']);
  assert.equal(await shareText('본문', { nav: { share: async () => { throw denied; } }, copy: async () => false }), 'failed');
});

test('reportHead: 접기 · 복사 옆에 「공유」 — 지원 브라우저에서만', () => {
  const source = readFileSync(new URL('../ui.js', import.meta.url), 'utf8');
  const start = source.indexOf('function reportHead(');
  const body = source.slice(start, source.indexOf('\n}\n', start));
  assert.match(body, /toggle, copyButton\(\(\) => copyText\(text\)\), canShareText\(\) \? shareButton\(text\) : null/);
});

test('bubble: 에이전트 글에만(서비스 봇 제외) 보고서 카드, 시각은 머리로', () => {
  const source = readFileSync(new URL('../ui.js', import.meta.url), 'utf8');
  const start = source.indexOf('function bubble(');
  const body = source.slice(start, source.indexOf('\n}\n', start));
  assert.match(body, /const report = entry\.isAgent && entry\.kind === 'text' && !isServiceDevice\(entry\.sender\) && isReport\(agentText\);/);
  assert.match(body, /if \(report\) body = reportBody\(agentText\);/);
  assert.match(body, /report \? reportHead\(entry, agentText, time\) : null/);
  assert.match(body, /report \? null : time/);
});

test('CSS: 보고서는 전체 폭 · 글줄 680 · 짧은 에이전트 답 520 · 접히면 본문 숨김', () => {
  const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
  assert.match(css, /\.bubble\.agent:not\(\.report\) \{ max-width: min\(78%, 520px\); \}/);
  assert.match(css, /\.bubble\.report \.body\.md > :not\(\.md-table\) \{ max-width: 680px; \}/);
  assert.match(css, /\.bubble\.report\.collapsed \.body, \.bubble\.report\.collapsed \.skill-chips \{ display: none; \}/);
});
