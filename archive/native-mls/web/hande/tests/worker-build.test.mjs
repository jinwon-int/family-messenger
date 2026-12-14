// #1060: 워커 판 — 브라우저가 옛 durable-worker.js 를 캐시에서 띄웠는지 페이지가 알 수 있게 한다.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {createWorkerBridge, EXPECTED_WORKER_BUILD} from '../worker-bridge.js';

const read = f => readFileSync(new URL(`../${f}`, import.meta.url), 'utf8');

// 워커 쪽 파일이 바뀌면 판을 올려야 한다. 아래 LOCK 은 그 판에서의 파일 해시다(WORKER_BUILD 값 자체는 빼고 잰다).
// 이 시험이 실패하면: durable-worker.js 의 WORKER_BUILD 와 worker-bridge.js 의 EXPECTED_WORKER_BUILD 를 같은 새 값으로
// 올리고, LOCK 을 {build: <새 값>, sha256: <실패 메시지의 새 해시>} 로 바꾼다.
const LOCK = {build: '2026-12-14.1', sha256: '36fbee913bd013fe466940c00843aae81d9045f31480af833b5c7b0261c6f432'};
const WORKER_FILES = ['durable-worker.js', 'session-store.js', 'history-store.js'];
const BUILD_LINE = /const WORKER_BUILD = '([^']*)';/;

function workerSourcesHash() {
  const h = createHash('sha256');
  for (const f of WORKER_FILES) {
    let s = read(f);
    if (f === 'durable-worker.js') s = s.replace(BUILD_LINE, "const WORKER_BUILD = '<build>';");
    h.update(`${f}\0${s}\0`);
  }
  return h.digest('hex');
}

test('#1060 the worker and the page name the same build', () => {
  const m = read('durable-worker.js').match(BUILD_LINE);
  assert.ok(m, 'durable-worker.js declares WORKER_BUILD');
  assert.equal(m[1], EXPECTED_WORKER_BUILD, 'WORKER_BUILD (durable-worker.js) = EXPECTED_WORKER_BUILD (worker-bridge.js)');
  assert.match(EXPECTED_WORKER_BUILD, /^[A-Za-z0-9._-]{1,32}$/);
  assert.match(read('durable-worker.js'), /self\.postMessage\(\{boot: true, build: WORKER_BUILD\}\);/, 'boot carries the build');
});

test('#1060 changing a worker file requires a new build', () => {
  const now = workerSourcesHash();
  assert.equal(LOCK.build, EXPECTED_WORKER_BUILD, 'LOCK.build follows the current build');
  assert.equal(now, LOCK.sha256,
    `워커 쪽 파일(${WORKER_FILES.join(' · ')})이 바뀌었습니다. WORKER_BUILD · EXPECTED_WORKER_BUILD 를 같은 새 값으로 올리고 ` +
    `이 시험의 LOCK 을 {build: <새 값>, sha256: '${now}'} 로 바꾸세요.`);
});

// 브리지: boot 메시지의 판을 기억한다(가짜 Worker — 만들어지면 바로 boot 를 보낸다).
function withFakeWorker(t, bootData) {
  const saved = Object.getOwnPropertyDescriptor(globalThis, 'Worker');
  class FakeWorker {
    constructor() {
      this.listeners = new Set();
      queueMicrotask(() => { for (const fn of [...this.listeners]) fn({data: bootData}); });
    }
    addEventListener(type, fn) { if (type === 'message') this.listeners.add(fn); }
    removeEventListener(type, fn) { if (type === 'message') this.listeners.delete(fn); }
    postMessage() {}
    terminate() {}
  }
  Object.defineProperty(globalThis, 'Worker', {value: FakeWorker, configurable: true, writable: true});
  t.after(() => { if (saved) Object.defineProperty(globalThis, 'Worker', saved); else delete globalThis.Worker; });
}

test('#1060 the bridge remembers the build a worker reports at boot', async t => {
  withFakeWorker(t, {boot: true, build: '2026-12-14.1'});
  const bridge = createWorkerBridge();
  assert.equal(bridge.buildOf('device'), undefined, 'not started yet');
  await bridge.spawn('device');
  assert.equal(bridge.buildOf('device'), '2026-12-14.1');
  bridge.stop('device');
  assert.equal(bridge.buildOf('device'), undefined, 'forgotten on stop');
});

test('#1060 an older worker without a build, or an odd value, reads as null', async t => {
  for (const data of [{boot: true}, {boot: true, build: '<script>'}, {boot: true, build: 7}, {boot: true, build: 'x'.repeat(33)}]) {
    await t.test(JSON.stringify(data), async t2 => {
      withFakeWorker(t2, data);
      const bridge = createWorkerBridge();
      await bridge.spawn('device');
      assert.equal(bridge.buildOf('device'), null);
    });
  }
});
