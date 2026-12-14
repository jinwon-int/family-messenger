// #1064: 「지난 상태줄 … 열지 않고 넘김」 기록을 1분에 한 줄로 묶는다.
//
// #978 A(#979)는 밀린·만료된 status 를 복호화하지 않고 넘기고, sync 한 번마다 그 수를 한 줄로 남겼다. 에이전트 방이 여럿이면
// 몇 초마다 한 줄씩 쌓여 「진단 기록 복사」의 최근 200줄을 거의 이 줄이 채웠다(2026-12-14 실측: 32분에 150줄 넘게). 복사본이
// 봇 한도(15 KiB)를 넘어 가장 최근 몇 분이 잘려 나갔다. 건너뛰는 동작은 그대로 두고, 기록만 모아서 낸다:
//
// - 처음 건너뛴 sync 는 바로 한 줄을 낸다(예전 줄과 같은 꼴).
// - 그 뒤 windowMs 안에 건너뛴 수는 쌓아 두고, windowMs 가 지난 뒤 첫 sync(건너뛴 것이 없어도)에서 한 줄로 낸다 —
//   방 수와 쌓인 시간을 붙인다. 쌓인 것이 없으면 아무 줄도 내지 않는다.
// - flush({force: true})는 창과 관계없이 쌓인 것을 낸다(진단 복사 직전 — 남은 수가 복사본에 들어가게).
//
// app.js 는 하나를 만들어 모든 방 세션이 같이 쓴다(앱 전체에서 1분에 한 줄). 주입이 없으면 세션마다 따로 만든다.

export const SKIP_LOG_WINDOW_MS = 60 * 1000;

/** 한 줄 문구. 한 방·한 번이면 예전 줄과 같고, 묶였으면 「— 방 M곳 · S초 동안」을 붙인다. */
export function skipLogLine({count, rooms = 1, seconds = 0}) {
  const tail = rooms > 1 || seconds > 0 ? ` — 방 ${rooms}곳 · ${seconds}초 동안` : '';
  return `지난 상태줄 ${count}건은 열지 않고 넘김${tail}`;
}

export function createSkipLogSummary({log, now = Date.now, windowMs = SKIP_LOG_WINDOW_MS} = {}) {
  let count = 0;
  let rooms = new Set();
  let firstAt = 0;
  let lastFlushAt = -Infinity;
  /** 쌓인 것을 한 줄로 낸다. 창이 아직이면(force 아님) 내지 않는다. 낸 줄 수(0 또는 1)를 돌려준다. */
  function flush({force = false} = {}) {
    if (count === 0) return 0;
    const t = now();
    if (!force && t - lastFlushAt < windowMs) return 0;
    const seconds = Math.max(0, Math.round((t - firstAt) / 1000));
    log?.(skipLogLine({count, rooms: rooms.size, seconds}));
    count = 0;
    rooms = new Set();
    lastFlushAt = t;
    return 1;
  }
  /** sync 한 번이 끝날 때마다 부른다(건너뛴 것이 0 이어도 — 창이 지난 남은 수를 내는 자리). */
  function note(room, skipped) {
    if (skipped > 0) {
      if (count === 0) firstAt = now();
      count += skipped;
      rooms.add(String(room));
    }
    return flush();
  }
  return {note, flush, pending: () => count};
}
