// #1064: 「지난 상태줄 … 넘김」 기록 묶기(skip-log.js) — 1분에 최대 한 줄, 합산, 0 이면 줄 없음, 남은 수 내보내기, 방 수.
import test from 'node:test';
import assert from 'node:assert/strict';
import {createSkipLogSummary, skipLogLine, SKIP_LOG_WINDOW_MS} from '../skip-log.js';

function harness(start = 1_700_000_000_000) {
  const clock = {t: start};
  const lines = [];
  const s = createSkipLogSummary({log: line => lines.push(line), now: () => clock.t});
  return {s, lines, clock};
}

test('#1064: the window is one minute', () => {
  assert.equal(SKIP_LOG_WINDOW_MS, 60_000);
});

test('#1064: the first skip is logged at once, in the old wording', () => {
  const {s, lines} = harness();
  assert.equal(s.note('family', 4), 1);
  assert.deepEqual(lines, ['지난 상태줄 4건은 열지 않고 넘김']);
  assert.equal(s.pending(), 0);
});

test('#1064: skips inside the window are summed and logged once after it', () => {
  const {s, lines, clock} = harness();
  s.note('a', 1);                       // first line, immediately
  clock.t += 5_000; s.note('a', 2);
  clock.t += 5_000; s.note('b', 3);
  clock.t += 20_000; s.note('c', 1);
  assert.equal(lines.length, 1, 'nothing more inside the minute');
  assert.equal(s.pending(), 6);
  clock.t += 30_000;                    // 60 s after the first line
  assert.equal(s.note('a', 0), 1, 'a sync with nothing skipped still flushes a due remainder');
  assert.equal(lines.length, 2);
  assert.equal(lines[1], '지난 상태줄 6건은 열지 않고 넘김 — 방 3곳 · 55초 동안');
  assert.equal(s.pending(), 0);
});

test('#1064: at most one line per minute however many syncs skip', () => {
  const {s, lines, clock} = harness();
  for (let i = 0; i < 600; i++) { s.note(`room${i % 23}`, 1); clock.t += 1_000; }   // 10 minutes, a skip every second
  assert.ok(lines.length <= 11, `got ${lines.length} lines for 10 minutes`);
  const total = lines.reduce((sum, l) => sum + Number(/(\d+)건/.exec(l)[1]), 0) + s.pending();
  assert.equal(total, 600, 'no skip count is lost');
});

test('#1064: nothing skipped means no line', () => {
  const {s, lines, clock} = harness();
  s.note('a', 0); clock.t += 120_000; s.note('a', 0);
  assert.equal(s.flush({force: true}), 0);
  assert.deepEqual(lines, []);
});

test('#1064: a forced flush writes the remainder inside the window (diagnostics copy)', () => {
  const {s, lines, clock} = harness();
  s.note('a', 1);
  clock.t += 10_000; s.note('b', 2);
  assert.equal(s.flush(), 0, 'not due yet');
  assert.equal(s.flush({force: true}), 1);
  assert.deepEqual(lines, ['지난 상태줄 1건은 열지 않고 넘김', '지난 상태줄 2건은 열지 않고 넘김'], 'one room, no span: the plain wording');
  assert.equal(s.pending(), 0);
});

test('#1064: line wording', () => {
  assert.equal(skipLogLine({count: 3}), '지난 상태줄 3건은 열지 않고 넘김');
  assert.equal(skipLogLine({count: 9, rooms: 2, seconds: 41}), '지난 상태줄 9건은 열지 않고 넘김 — 방 2곳 · 41초 동안');
});
