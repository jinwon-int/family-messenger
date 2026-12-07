// 리디자인 4차-3 결정 1(#954, 방향안 1c): 에이전트의 긴 답 = 보고서 카드. DOM 없는 CI 용 — 순수 함수와 소스 규칙만 본다.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { reportSummary } from '../ui.js';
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

test('reportHead: 접기 · 복사 옆에 「공유」 — 시스템 공유 시트 없이 늘 보인다(오너 2026-12-07)', () => {
  const source = readFileSync(new URL('../ui.js', import.meta.url), 'utf8');
  const start = source.indexOf('function reportHead(');
  const body = source.slice(start, source.indexOf('\n}\n', start));
  assert.match(body, /toggle, copyButton\(\(\) => copyText\(text\)\), shareButton\(text\)\)/);
});

test('공유: 시스템 공유 시트(navigator.share)를 쓰지 않고 「공유할 방」 시트로 방 화면 props 의 onShareReport 를 부른다', () => {
  const source = readFileSync(new URL('../ui.js', import.meta.url), 'utf8');
  assert.doesNotMatch(source, /navigator\.share|nav\.share|canShareText|shareText\(/);
  const start = source.indexOf('function shareButton(');
  const body = source.slice(start, source.indexOf('\n}\n', start));
  assert.match(body, /liveProps\.get\(screen\)/);
  assert.match(body, /openShareSheet\(/);
  assert.match(body, /props\.onShareReport\(roomId, text\)/);
  const sheet = source.slice(source.indexOf('export function openShareSheet('));
  assert.match(sheet.slice(0, sheet.indexOf('\n}\n')), /onclick: \(\) => \{ close\(\); onPick\?\.\(target\.roomId\); \}/);
});

test('app: 공유 후보는 지금 방·미참여·정지·첫 sync 전인 방을 빼고, 보내기는 작성창과 같은 queueSend', () => {
  const source = readFileSync(new URL('../app.js', import.meta.url), 'utf8');
  assert.match(source, /shareTargets: shareTargets\(rows, roomId\), onShareReport: shareReport,/);
  const t = source.slice(source.indexOf('function shareTargets('));
  assert.match(t.slice(0, t.indexOf('\n  }\n')), /row\.roomId !== currentId/);
  assert.match(t.slice(0, t.indexOf('\n  }\n')), /S\?\.joined && !S\.halted && S\.live/);
  const r = source.slice(source.indexOf('function shareReport('));
  const body = r.slice(0, r.indexOf('\n  }\n'));
  assert.match(body, /consentRequired\(R\)/);
  assert.match(body, /R\.session\.checkSend\(\)/);
  assert.match(body, /queueSend\(roomId, R, text\)/);
});

test('문구: 공유할 방 · 안내 · 빈 상태 · 결과', () => {
  assert.equal(strings.chat.reportShareTitle, '공유할 방');
  assert.equal(strings.chat.reportShareEmpty, '보고서를 보낼 수 있는 다른 방이 없어요.');
  assert.equal(strings.chat.reportShared, '보냈어요');
  assert.equal(strings.chat.reportShareFailed, '보내지 못했어요');
  assert.equal(strings.chat.reportSharedTo('가족'), '「가족」에 보고서를 보냈어요');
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
