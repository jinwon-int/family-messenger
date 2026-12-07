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

test('bubble: 에이전트 글(서비스 봇 제외)과 플릿 알림만 보고서 카드, 시각은 머리로', () => {
  const source = readFileSync(new URL('../ui.js', import.meta.url), 'utf8');
  const start = source.indexOf('function bubble(');
  const body = source.slice(start, source.indexOf('\n}\n', start));
  assert.match(body, /const agentReport = entry\.isAgent && entry\.kind === 'text' && !isServiceDevice\(entry\.sender\) && isReport\(agentText\);/);
  assert.match(body, /const report = agentReport \|\| fleetReport;/);
  assert.match(body, /if \(agentReport\) body = reportBody\(agentText\);/);
  assert.match(body, /report \? reportHead\(entry, reportText, time\) : null/);
  assert.match(body, /report \? null : time/);
});

test('bubble: 플릿 알림 보고서 — 노드 알림은 길이와 상관없이, 릴레이 글은 긴 것만. 본문은 평문 그대로(오너 2026-12-07)', () => {
  const source = readFileSync(new URL('../ui.js', import.meta.url), 'utf8');
  const start = source.indexOf('function bubble(');
  const body = source.slice(start, source.indexOf('\n}\n', start));
  // 플릿 알림 봇 글에만 — 카드·번개장터 같은 다른 서비스 봇은 말풍선 그대로.
  assert.match(body, /const fleetReport = entry\.kind === 'text' && isFleetDevice\(entry\.sender\) && \(isNodeAlert\(entry\.body\) \|\| isReport\(entry\.body\)\);/);
  // 「복사」·「공유」 글은 ok/hold 블록을 뗀 글, 접힌 한 줄은 첫 줄.
  assert.match(body, /const reportText = fleetReport \? alertShareText\(entry\.body\) : agentText;/);
  assert.match(body, /reportSummary\(fleetReport \? reportText\.split\('\\n', 1\)\[0\] : reportText\)/);
  // 본문은 서비스 봇 평문 가지(허용 링크 · #번호 이동) 그대로 — 마크다운으로 풀지 않는다.
  assert.match(body, /else if \(entry\.kind === 'text' && isServiceDevice\(entry\.sender\)\) body = el\('div', \{ class: 'body' \}, serviceLinkNodes\(entry\.body, links\.serviceHosts, isFleetDevice\(entry\.sender\)\)\);/);
  assert.match(body, /\$\{fleetReport \? ' fleet-report' : ''\}/);
});

test('CSS: 플릿 알림 보고서 본문은 보고서 글 크기·여백, 접히면 미리보기 카드도 숨김', () => {
  const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
  assert.match(css, /\.bubble\.fleet-report \.body \{ font-size: 1rem; line-height: 1\.7; padding: var\(--space-4\) var\(--space-5\); \}/);
  assert.match(css, /\.bubble\.fleet-report\.collapsed \.link-preview \{ display: none; \}/);
});

test('CSS: 보고서는 전체 폭 · 글줄 680 · 짧은 에이전트 답 520 · 접히면 본문 숨김', () => {
  const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
  assert.match(css, /\.bubble\.agent:not\(\.report\) \{ max-width: min\(78%, 520px\); \}/);
  assert.match(css, /\.bubble\.report \.body\.md > :not\(\.md-table\) \{ max-width: 680px; \}/);
  assert.match(css, /\.bubble\.report\.collapsed \.body, \.bubble\.report\.collapsed \.skill-chips \{ display: none; \}/);
});

test('bubble: 내가 공유·붙여넣은 긴 보고서(isReport)는 me-report — 에이전트 보고서와 겹치지 않는다(오너 2026-12-07)', () => {
  const source = readFileSync(new URL('../ui.js', import.meta.url), 'utf8');
  const start = source.indexOf('function bubble(');
  const body = source.slice(start, source.indexOf('\n}\n', start));
  assert.match(body, /const meReport = !report && entry\.isMe && !entry\.isAgent && entry\.kind === 'text' && hasMarkdown\(entry\.body\) && isReport\(entry\.body\);/);
  assert.match(body, /\$\{meReport \? ' me-report' : ''\}/);
});

test('CSS: 내 서식 글은 본문이 말풍선 폭을 따르고(넘침 방지), 긴 보고서는 종이 면 + 불 줄, 전송 상태 규칙이 뒤에서 덮는다', () => {
  const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
  assert.match(css, /\.bubble\[data-me="true"\]:has\(\.body\.md\) \{ align-items: stretch; \}/);
  assert.match(css, /\.bubble\[data-me="true"\]:has\(\.body\.md\) > :not\(\.body\) \{ align-self: flex-end; \}/);
  assert.match(css, /\.bubble\[data-me="true"\] \.body\.md \{ min-width: 0; max-width: 100%; \}/);
  const meReport = css.indexOf('.bubble[data-me="true"].me-report .body {');
  assert.ok(meReport > 0);
  assert.match(css.slice(meReport, css.indexOf('\n', meReport)), /background: var\(--surface\); color: var\(--text\);.*border-right: 4px solid var\(--ember\)/);
  // queued·failed 표시가 보고서 면에 가려지지 않게: 전송 상태 규칙이 같은 특이도로 뒤에 온다.
  assert.ok(css.indexOf('.bubble[data-me="true"].queued .body {') > meReport);
});
