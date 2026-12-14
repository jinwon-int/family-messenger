// Page ↔ durable worker bridge (openmls-browser web/main.js, as a module instead of
// window globals). One worker; the messages that run the custody scrypt (logN 18 —
// seconds on a desktop core, far longer on a phone, #243 2-c) get their own generous
// deadline instead of a lower KDF: `init` (single store), and in multi-store mode
// `init_multi` (identity store, plus a second KDF when a stage-2 database is migrated),
// `open_room` (a sibling database sealed under another capsule) and `reset_room`
// (IndexedDB deletion can block on another tab). 2026-10-19: the owner's PC hit the
// 10 s default on `init_multi` and saw the fatal screen (#431).
export const KDF_METHODS = new Set(['init', 'init_multi', 'open_room', 'reset_room']);
// #1060: the durable worker build this page was shipped with. The worker reports its own build in
// its boot message; a different (or missing) value means the browser started a cached old worker
// script next to a newer page (seen 2026-12-14: a plain reload kept the old worker, a hard reload
// fixed it). Bump together with WORKER_BUILD in durable-worker.js (tests/worker-build.test.mjs).
export const EXPECTED_WORKER_BUILD = '2026-12-14.1';
const BUILD = /^[A-Za-z0-9._-]{1,32}$/;
export function createWorkerBridge({workerUrl = './durable-worker.js', bootDeadline = 30000, callDeadline = 10000, initDeadline = 180000} = {}) {
  const workers = new Map();
  const builds = new Map();   // name → the build the worker reported at boot (null: none, an older worker)
  let serial = 0;
  function spawn(name) {
    return new Promise((resolve, reject) => {
      if (workers.has(name)) { reject(new Error('duplicate worker')); return; }
      const worker = new Worker(workerUrl, {type: 'module'});
      workers.set(name, worker);
      const forget = () => { worker.terminate(); if (workers.get(name) === worker) { workers.delete(name); builds.delete(name); } };
      const timer = setTimeout(() => { forget(); reject(new Error('boot deadline')); }, bootDeadline);
      worker.addEventListener('message', function boot({data}) {
        if (data && data.boot) {
          clearTimeout(timer); worker.removeEventListener('message', boot);
          builds.set(name, typeof data.build === 'string' && BUILD.test(data.build) ? data.build : null);
          resolve();
        }
      });
      // A worker that failed to boot must not keep its name (review 2 L-12).
      worker.addEventListener('error', () => { clearTimeout(timer); forget(); reject(new Error('boot failure')); }, {once: true});
    });
  }
  function call(name, method, argument) {
    return new Promise((resolve, reject) => {
      const worker = workers.get(name);
      if (!worker) { reject(new Error('missing worker')); return; }
      const id = ++serial;
      const timer = setTimeout(() => {
        worker.terminate(); if (workers.get(name) === worker) { workers.delete(name); builds.delete(name); }
        cleanup(); reject(new Error('worker deadline'));
      }, KDF_METHODS.has(method) ? initDeadline : callDeadline);
      const onmessage = ({data}) => { if (data.id !== id) return; cleanup(); resolve(data); };
      const onerror = () => { cleanup(); reject(new Error('worker failure')); };
      function cleanup() { clearTimeout(timer); worker.removeEventListener('message', onmessage); worker.removeEventListener('error', onerror); }
      worker.addEventListener('message', onmessage);
      worker.addEventListener('error', onerror);
      worker.postMessage({id, method, argument});
    });
  }
  function stop(name) { workers.get(name)?.terminate(); workers.delete(name); builds.delete(name); }
  /** #1060: the build the running worker reported (null: an older worker without one; undefined: not started). */
  const buildOf = name => builds.get(name);
  return {spawn, call, stop, has: name => workers.has(name), buildOf};
}
