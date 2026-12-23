#!/usr/bin/env node
// 한데 웹 화면 촬영 · 모아 보기 · 전후 비교. 설치할 것 없음(Node 22 이상 + Chrome 또는 Chromium).
//
//   node shoot.mjs serve                                                브라우저로 직접 보기(주소를 알려 준다)
//   node shoot.mjs shoot   --out shots/after                            전부 찍기(장면 40 × 테마 4 × 크기 2)
//   node shoot.mjs shoot   --out shots/after --scenes work,family --themes night,sun --sizes pc,phone
//   node shoot.mjs sheet   --in shots/before --out shots/before-sheets  장면마다 네 테마를 한 장으로
//   node shoot.mjs compare --before shots/before --after shots/after --out shots/compare   왼쪽 전, 오른쪽 후
//   node shoot.mjs board   --sets "지금=shots/before,A=shots/a,B=shots/b" --out board.html   여러 벌을 HTML 한 장으로(사람이 보고 고르는 용도)
//                          [--notes notes.html] 를 붙이면 그 파일의 HTML 을 그림 위에 넣는다. <article> 하나가 한 칸이다.
//   node shoot.mjs audit   --out audit.json                             대비 · 넘침 · 누르는 크기 · 잘림을 잰다
//   node shoot.mjs patch                                                바뀐 칸만 갈아 끼운 화면이 새로 그린 화면과 같은지 본다
//
// 웹 폴더는 이 폴더의 위(archive/native-mls/web/hande)다. 고치기 전 모습과 견주려면 다른 체크아웃의 폴더를 --web 으로 준다. 웹 폴더에는 아무것도 쓰지 않는다.
// 이 폴더(tools/)는 배포하지 않는다(build.sh 목록에 없다). 장면의 사람 · 대화 · 파일 · 주소는 전부 지어낸 것이다 — 실제 것을 넣지 않는다.
// --sizes 는 pc(1440x900) · phone(390x844) · tablet(1024x768) 또는 1280x800 처럼 직접.
// Chrome 을 못 찾으면 환경 변수 CHROME 에 실행 파일 경로를 준다.
import {createServer} from 'node:http';
import {spawn} from 'node:child_process';
import {existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync} from 'node:fs';
import {readFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {basename, dirname, extname, join, normalize, resolve, sep} from 'node:path';
import {fileURLToPath, pathToFileURL} from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const SIZES = {pc: [1440, 900, false], phone: [390, 844, true], tablet: [1024, 768, true]};
const THEMES = ['night', 'day', 'sun', 'office'];
const THEME_LABEL = {night: '밤', day: '낮불', sun: '볕', office: 'office', auto: '시스템'};
const TYPES = {'.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml', '.png': 'image/png', '.json': 'application/json', '.webmanifest': 'application/manifest+json', '.wasm': 'application/wasm', '.ttf': 'font/ttf', '.woff2': 'font/woff2'};

function options(argv) {
  const out = {};
  for (let i = 0; i < argv.length; i += 1) {
    if (!argv[i].startsWith('--')) throw new Error(`모르는 인자: ${argv[i]}`);
    out[argv[i].slice(2)] = argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[(i += 1)] : true;
  }
  return out;
}
const list = (value, fallback) => (typeof value === 'string' && value !== 'all' ? value.split(',').map((s) => s.trim()).filter(Boolean) : fallback);
const webOf = (opts) => (typeof opts.web === 'string' ? resolve(opts.web) : resolve(HERE, '..'));
const need = (opts, name) => { if (typeof opts[name] !== 'string') throw new Error(`--${name} 이 필요합니다`); return resolve(opts[name]); };
function sizeOf(name) {
  if (SIZES[name]) return SIZES[name];
  const m = /^(\d{3,4})x(\d{3,4})$/.exec(name);
  if (!m) throw new Error(`모르는 크기: ${name}`);
  return [Number(m[1]), Number(m[2]), Number(m[1]) < 700];
}

// ---- 서버: 웹 폴더를 그대로 내주고, /__scenes__/ 만 이 폴더에서 내준다 ----
// 사진 자리에 쓰는 그림(지어낸 풍경). 실제 사진은 쓰지 않는다.
const picture = (n) => `<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="800" viewBox="0 0 1200 800"><defs><linearGradient id="s" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${n === '2' ? '#7FB3D5' : '#31415E'}"/><stop offset="1" stop-color="${n === '2' ? '#EAF4F4' : '#E9A178'}"/></linearGradient></defs><rect width="1200" height="800" fill="url(#s)"/><circle cx="860" cy="430" r="70" fill="#FFE3B8"/><path d="M0 560 L220 400 L420 540 L640 360 L900 560 L1200 420 V800 H0Z" fill="#3E4B5E"/><path d="M0 640 L300 540 L620 660 L920 560 L1200 640 V800 H0Z" fill="#27313F"/></svg>`;

function startServer(web) {
  const inside = (base, path) => { const full = normalize(join(base, path)); return full === base || full.startsWith(base + sep) ? full : null; };
  const server = createServer(async (req, res) => {
    const url = new URL(req.url, 'http://localhost');
    const send = (status, type, body) => { res.writeHead(status, {'content-type': `${type}; charset=utf-8`, 'cache-control': 'no-store'}); res.end(body); };
    try {
      const path = decodeURIComponent(url.pathname);
      const photo = /^\/__scenes__\/photo\/(\w+)\.svg$/.exec(path);
      if (photo) return send(200, TYPES['.svg'], picture(photo[1]));
      if (path === '/v2/preview') {
        const host = new URL(url.searchParams.get('url')).hostname;
        return send(200, TYPES['.json'], JSON.stringify({site: host, title: '동네칼국수 — 바지락 칼국수와 손만두', description: '매일 11시부터 21시까지. 단체석은 하루 전에 예약해 주세요.', image: '/v2/preview/image?u=1'}));
      }
      if (path === '/v2/preview/image') return send(200, TYPES['.svg'], picture('2'));
      const file = path.startsWith('/__scenes__/') ? inside(HERE, path.slice('/__scenes__/'.length)) : inside(web, path === '/' ? 'index.html' : path.slice(1));
      if (!file) return send(403, 'text/plain', '');
      const body = await readFile(file);
      res.writeHead(200, {'content-type': `${TYPES[extname(file)] ?? 'application/octet-stream'}${/\.(png|wasm|ttf|woff2)$/.test(file) ? '' : '; charset=utf-8'}`, 'cache-control': 'no-store'});
      return res.end(body);
    } catch { return send(404, 'text/plain', '없음'); }
  });
  return new Promise((ok) => server.listen(0, '127.0.0.1', () => ok({port: server.address().port, close: () => server.close()})));
}

// ---- Chrome (개발자 도구 프로토콜) ----
function findChrome() {
  const candidates = [process.env.CHROME, '/usr/bin/google-chrome', '/usr/bin/google-chrome-stable', '/usr/bin/chromium', '/usr/bin/chromium-browser',
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', '/Applications/Chromium.app/Contents/MacOS/Chromium',
    'C:/Program Files/Google/Chrome/Application/chrome.exe', 'C:/Program Files (x86)/Google/Chrome/Application/chrome.exe'];
  const found = candidates.find((path) => path && existsSync(path));
  if (!found) throw new Error('Chrome 을 찾지 못했습니다. CHROME=<실행 파일 경로> 를 붙여 다시 실행하세요.');
  return found;
}

async function startChrome() {
  if (typeof WebSocket !== 'function') throw new Error(`Node 22 이상이 필요합니다(지금 ${process.version}).`);
  const profile = mkdtempSync(join(tmpdir(), 'hande-shots-'));
  const args = ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`, '--no-first-run', '--no-default-browser-check', '--hide-scrollbars', '--force-color-profile=srgb',
    '--disable-gpu', '--disable-dev-shm-usage', '--disable-extensions', '--allow-file-access-from-files', ...(process.getuid?.() === 0 ? ['--no-sandbox'] : []), 'about:blank'];
  const child = spawn(findChrome(), args, {stdio: ['ignore', 'ignore', 'pipe']});
  const exited = new Promise((ok) => child.once('exit', ok));
  const wait = (ms) => new Promise((ok) => setTimeout(ok, ms));
  const endpoint = await new Promise((ok, fail) => {
    let log = '';
    const timer = setTimeout(() => fail(new Error(`Chrome 이 열리지 않았습니다.\n${log.slice(-800)}`)), 20_000);
    child.stderr.on('data', (chunk) => { log += chunk; const m = /DevTools listening on (ws:\/\/\S+)/.exec(log); if (m) { clearTimeout(timer); ok(m[1]); } });
    child.on('exit', () => { clearTimeout(timer); fail(new Error(`Chrome 이 바로 닫혔습니다.\n${log.slice(-800)}`)); });
  });
  const socket = new WebSocket(endpoint);
  await new Promise((ok, fail) => { socket.onopen = ok; socket.onerror = () => fail(new Error('Chrome 에 연결하지 못했습니다.')); });
  let id = 0;
  const waiting = new Map();
  socket.onmessage = ({data}) => { const msg = JSON.parse(data); const entry = waiting.get(msg.id); if (!entry) return; waiting.delete(msg.id); if (msg.error) entry.fail(new Error(`${entry.method}: ${msg.error.message}`)); else entry.ok(msg.result); };
  const send = (method, params = {}, sessionId) => new Promise((ok, fail) => { id += 1; waiting.set(id, {ok, fail, method}); socket.send(JSON.stringify({id, method, params, ...(sessionId ? {sessionId} : {})})); });
  return {
    async page() {
      const {targetId} = await send('Target.createTarget', {url: 'about:blank', newWindow: true});   // 탭마다 창을 따로 — 가려진 탭은 화면 갱신이 멈춘다
      const {sessionId} = await send('Target.attachToTarget', {targetId, flatten: true});
      const cmd = (method, params) => send(method, params, sessionId);
      await cmd('Page.enable');
      await cmd('Emulation.setFocusEmulationEnabled', {enabled: true});
      await cmd('Emulation.setTimezoneOverride', {timezoneId: 'Asia/Seoul'});
      return {cmd, close: () => send('Target.closeTarget', {targetId})};
    },
    async close() {
      // Chrome 이 완전히 닫힌 뒤에 임시 폴더를 지운다. 못 지워도 찍은 결과는 그대로다.
      try { await Promise.race([send('Browser.close'), wait(2000)]); } catch { /* 이미 닫힘 */ }
      await Promise.race([exited, wait(3000)]);
      child.kill('SIGKILL'); socket.close();
      for (let i = 0; i < 10; i += 1) { try { rmSync(profile, {recursive: true, force: true}); return; } catch { await wait(200); } }
      console.warn(`임시 폴더를 지우지 못했습니다(지워도 됩니다): ${profile}`);
    },
  };
}

async function evaluate(page, expression) {
  const {result, exceptionDetails} = await page.cmd('Runtime.evaluate', {expression, returnByValue: true, awaitPromise: true});
  if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
  return result.value;
}
/** 페이지 안에서 함수를 부른다. 값은 인자로 넘긴다 — 글자로 이어 붙여 코드를 만들지 않는다. fn 은 바깥 변수를 쓰지 않는다. */
async function call(page, fn, ...args) {
  const {result: {objectId}} = await page.cmd('Runtime.evaluate', {expression: 'globalThis'});
  const {result, exceptionDetails} = await page.cmd('Runtime.callFunctionOn', {objectId, functionDeclaration: fn.toString(), arguments: args.map((value) => ({value})), returnByValue: true, awaitPromise: true});
  if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
  return result.value;
}
/** 페이지가 body[data-ready] 를 붙일 때까지 기다린다. 장면이 오류를 냈으면 그 글을 던진다. */
async function open(page, url, [width, height, mobile], scale = 1) {
  await page.cmd('Emulation.setDeviceMetricsOverride', {width, height, deviceScaleFactor: scale, mobile});
  await page.cmd('Emulation.setTouchEmulationEnabled', {enabled: mobile});
  await page.cmd('Page.navigate', {url});
  const until = Date.now() + 15_000;
  while (Date.now() < until) {
    const state = await call(page, (want) => { const d = document.body?.dataset; return location.href === want && d ? [d.ready ?? null, d.error ?? null] : [null, null]; }, url).catch(() => [null, null]);
    if (state[1]) throw new Error(state[1]);
    if (state[0]) return;
    await new Promise((r) => setTimeout(r, 25));
  }
  throw new Error(`15초 안에 그려지지 않았습니다: ${url}`);
}
/** 장면을 그린다. 먼저 보이지 않는 자리를 마우스로 눌러 둔다 — 안 그러면 시트가 키보드로 연 것처럼 포커스 선이 그려진다. */
async function show(page, scene, theme) {
  await evaluate(page, "document.getElementById('app').replaceChildren()");
  for (const type of ['mousePressed', 'mouseReleased']) await page.cmd('Input.dispatchMouseEvent', {type, x: 4, y: 4, button: 'left', clickCount: 1});
  const problem = await call(page, (name, look) => globalThis.handeShow(name, look), scene, theme);
  if (problem) throw new Error(`${theme}: ${problem}`);
  // 움직이는 것은 끝까지 보내고, 끝이 없는 것(불러오는 원)은 처음에 세운다 — 찍는 때에 따라 그림이 달라지지 않게.
  await call(page, () => { for (const motion of document.getAnimations()) { try { motion.finish(); } catch { motion.pause(); motion.currentTime = 0; } } });
}
async function capture(page, file, clip = null) {
  const {data} = await page.cmd('Page.captureScreenshot', {format: 'png', ...(clip ? {clip: {...clip, scale: 1}, captureBeyondViewport: true} : {})});
  writeFileSync(file, Buffer.from(data, 'base64'));
}
/** 일을 탭 몇 개에 나눠 돌린다. 하나가 실패해도 나머지는 계속하고, 실패 목록을 돌려준다. */
async function run(chrome, jobs, work, tabs) {
  const failed = [];
  const queue = [...jobs];
  await Promise.all(Array.from({length: Math.min(tabs, jobs.length)}, async () => {
    const page = await chrome.page();
    for (let job = queue.shift(); job; job = queue.shift()) {
      try { await work(page, job); } catch (error) { failed.push(`${job.name}: ${String(error.message).split('\n')[0]}`); }
    }
    await page.close();
  }));
  return failed;
}

// ---- 명령 ----
/** 서버와 Chrome 을 띄우고 장면 목록을 읽은 뒤 work 를 부른다. 끝나면 모두 닫는다. */
async function withScenes(opts, work) {
  const web = webOf(opts);
  if (!existsSync(join(web, 'ui.js'))) throw new Error(`ui.js 가 없습니다: ${web}`);
  const server = await startServer(web), chrome = await startChrome();
  const base = `http://127.0.0.1:${server.port}/__scenes__/scenes.html`;
  try {
    const probe = await chrome.page();
    await open(probe, `${base}?scene=list&theme=night`, SIZES.pc);
    const captions = JSON.parse(await evaluate(probe, 'document.body.dataset.captions'));
    // 한글 글꼴이 없으면 네모(두부)로 찍힌다 — 미리 알린다.
    const hangul = await evaluate(probe, `(() => { const c = document.createElement('canvas').getContext('2d'); c.font = '32px system-ui, sans-serif'; const w = (s) => c.measureText(s).width; const px = (s) => { c.clearRect(0, 0, 64, 64); c.fillText(s, 4, 40); return c.getImageData(0, 0, 64, 64).data.reduce((a, b) => a + b, 0); }; return w('가') > 0 && px('가') !== px('힣'); })()`);
    if (!hangul) console.warn('주의: 한글 글꼴이 없는 컴퓨터입니다. 글자가 네모로 찍힙니다(예: fonts-noto-cjk 설치).');
    await probe.close();
    const scenes = list(opts.scenes, Object.keys(captions)), themes = list(opts.themes, THEMES), sizes = list(opts.sizes, ['pc', 'phone']);
    const unknown = scenes.filter((name) => !captions[name]);
    if (unknown.length) throw new Error(`모르는 장면: ${unknown.join(', ')}\n있는 장면: ${Object.keys(captions).join(', ')}`);
    const jobs = scenes.flatMap((scene) => sizes.map((size) => ({name: `${scene}__${size}`, scene, size})));
    await work({chrome, base, captions, jobs, themes});
  } finally { await chrome.close(); server.close(); }
}

async function shoot(opts) {
  const out = need(opts, 'out');
  mkdirSync(out, {recursive: true});
  await withScenes(opts, async ({chrome, base, captions, jobs, themes}) => {
    const started = Date.now();
    let taken = 0;
    const failed = await run(chrome, jobs, async (page, job) => {
      // 장면마다 한 번 불러오고, 테마는 그 자리에서 바꿔 다시 그린다.
      await open(page, `${base}?scene=${job.scene}&theme=${themes[0]}`, sizeOf(job.size), Number(opts.scale) || 1);
      for (const theme of themes) {
        await show(page, job.scene, theme);
        await capture(page, join(out, `${job.name}__${theme}.png`));
        taken += 1;
      }
    }, Number(opts.tabs) || 3);
    writeFileSync(join(out, 'captions.json'), JSON.stringify(captions, null, 1));
    console.log(`${taken}장 찍음 · 실패 ${failed.length} · ${((Date.now() - started) / 1000).toFixed(1)}초 → ${out}`);
    for (const line of failed) console.log(`  실패 ${line}`);
    if (failed.length) process.exitCode = 1;
  });
}

/** 브라우저 안에서 도는 점검. 눈으로 놓치기 쉬운 것만 잰다 — 보기 좋은지는 사진으로 판단한다. */
function auditPage() {
  const found = new Map();
  const nameOf = (el) => {
    const own = (e) => e.dataset?.testid ? `[${e.dataset.testid}]` : `${e.tagName.toLowerCase()}${[...e.classList].slice(0, 2).map((c) => `.${c}`).join('')}`;
    const parent = el.parentElement?.closest('[class]');
    return el.classList.length || el.dataset?.testid || !parent ? own(el) : `${own(parent)} ${own(el)}`;
  };
  const add = (kind, el, score, detail) => { const where = nameOf(el), key = `${kind}|${where}`, old = found.get(key); if (!old || score < old.score) found.set(key, {kind, where, score, detail}); };
  const canvas = document.createElement('canvas').getContext('2d', {willReadFrequently: true}), cache = new Map();
  const rgba = (css) => { if (!cache.has(css)) { canvas.clearRect(0, 0, 1, 1); canvas.fillStyle = css; canvas.fillRect(0, 0, 1, 1); const [r, g, b, a] = canvas.getImageData(0, 0, 1, 1).data; cache.set(css, [r, g, b, a / 255]); } return cache.get(css); };
  const over = ([r, g, b, a], under) => [r, g, b].map((v, i) => v * a + under[i] * (1 - a)).concat(1);
  const light = (c) => { const [r, g, b] = c.slice(0, 3).map((v) => { v /= 255; return v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; }); return 0.2126 * r + 0.7152 * g + 0.0722 * b; };
  const ratio = (a, b) => { const [x, y] = [light(a), light(b)].sort((m, n) => n - m); return (x + 0.05) / (y + 0.05); };
  const hex = (c) => `#${c.slice(0, 3).map((v) => Math.round(v).toString(16).padStart(2, '0')).join('')}`;
  /** 글자 뒤에 깔릴 수 있는 색들. 그라데이션이면 색마다 하나라, 결과는 가장 나쁜 자리의 값이다. */
  const backs = (el) => {
    const layers = [];
    for (let e = el; e; e = e.parentElement) {
      const s = getComputedStyle(e), stops = s.backgroundImage === 'none' ? null : s.backgroundImage.match(/(?:rgba?|color|oklab|oklch)\([^)]*\)/g);
      if (stops) layers.push(stops.map(rgba));
      const c = rgba(s.backgroundColor);
      if (c[3] > 0) layers.push([c]);
      if (c[3] >= 0.999) break;
    }
    return layers.reverse().reduce((under, layer) => under.flatMap((u) => layer.map((c) => over(c, u))), [[255, 255, 255, 1]]);
  };
  const top = [...document.querySelectorAll('dialog[open]')].pop() ?? document.body;
  const seen = (el) => { const r = el.getBoundingClientRect(), s = getComputedStyle(el); return r.width > 1 && r.height > 1 && s.visibility !== 'hidden' && s.opacity !== '0'; };
  const textOf = (el) => { const copy = el.cloneNode(true); copy.querySelectorAll('.visually-hidden, svg').forEach((n) => n.remove()); return copy.textContent.trim(); };
  const scrolls = (el) => { for (let e = el.parentElement; e && e !== document.body; e = e.parentElement) if (getComputedStyle(e).overflowX !== 'visible') return true; return false; };

  // 1. 글자 대비(4.5, 큰 글자 3). 꺼진 단추는 뺀다.
  const walker = document.createTreeWalker(top, NodeFilter.SHOW_TEXT);
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const el = node.parentElement;
    if (!/[\p{L}\p{N}]/u.test(node.data) || !seen(el) || el.closest('.visually-hidden, :disabled, [aria-disabled="true"], script, style')) continue;
    const s = getComputedStyle(el), size = parseFloat(s.fontSize), limit = size >= 24 || (size >= 18.6 && Number(s.fontWeight) >= 700) ? 3 : 4.5;
    let alpha = 1; for (let e = el; e; e = e.parentElement) alpha *= Number(getComputedStyle(e).opacity);
    const color = rgba(s.color);
    for (const back of backs(el)) {
      const shown = over([color[0], color[1], color[2], color[3] * alpha], back), value = ratio(shown, back);
      if (value < limit - 0.005) add('대비', el, value, `${value.toFixed(2)}:1 (기준 ${limit}) ${hex(shown)} / ${hex(back)} 「${node.data.trim().slice(0, 16)}」`);
    }
  }
  // 2. 점 · 표지처럼 글자가 아닌 표시(3:1), 진행 막대의 켜짐/꺼짐.
  for (const el of top.querySelectorAll('.bell-badge, .activity-dot')) {
    const fill = rgba(getComputedStyle(el).backgroundColor);
    if (!seen(el) || fill[3] < 0.5) continue;
    const value = Math.min(...backs(el.parentElement).map((back) => ratio(over(fill, back), back)));
    if (value < 3) add('표시 대비', el, value, `${value.toFixed(2)}:1 (기준 3)`);
  }
  // 둘레 표지의 점과 그림: 표지의 바탕 원에 대고 잰다(큰 둘레 그림은 뒤 바탕에). 속이 빈 점은 테두리 색으로 읽힌다.
  for (const el of top.querySelectorAll('.ring-seat, .ring-fire, .mark path:not(.mk-gap, .mk-heart, .mk-core)')) {
    const s = getComputedStyle(el), ring = el.closest('.ring');
    if (s.display === 'none' || !seen(el)) continue;
    const disc = ring.querySelector('.ring-bg'), unders = disc ? [rgba(getComputedStyle(disc).fill)] : backs(ring);
    const value = Math.min(...unders.map((under) => Math.max(...[s.fill, s.stroke].filter((c) => c !== 'none').map((c) => ratio(over(rgba(c), under), under)))));
    if (value < 3) add('표시 대비', el, value, `${value.toFixed(2)}:1 (기준 3)`);
  }
  for (const bar of top.querySelectorAll('.step-bar')) {
    const [on, off] = ['.on', 'span:not(.on)'].map((part) => bar.querySelector(part)).map((el) => el && getComputedStyle(el));   // 막대는 칸 위의 선이다
    if (on && off && ratio(rgba(on.borderTopColor), rgba(off.borderTopColor)) < 1.2 && parseFloat(on.borderTopWidth) < parseFloat(off.borderTopWidth) * 1.5) add('표시 대비', bar, 1, '지난 칸과 남은 칸이 색도 굵기도 같음');
  }
  // 3. 폰에서 누르는 크기(44).
  if (innerWidth < 700) for (const el of top.querySelectorAll('button, a[href], summary, select, label:has(input), input:not([type="hidden"])')) {
    if (!seen(el) || getComputedStyle(el).display === 'inline' || (el.matches('input') && el.closest('label'))) continue;
    const r = el.getBoundingClientRect(), small = Math.min(r.width, r.height);
    if (small < 43.5) add('누르는 크기', el, small, `${Math.round(r.width)}×${Math.round(r.height)}`);
  }
  // 4. 화면이나 말풍선 밖으로 나감.
  for (const el of top.querySelectorAll('*')) {
    if (!seen(el)) continue;
    const r = el.getBoundingClientRect(), box = el.closest('.bubble .body');
    if ((r.right > innerWidth + 1 || r.left < -1) && !scrolls(el)) add('화면 밖', el, innerWidth - r.right, `${Math.round(Math.max(r.right - innerWidth, -r.left))}px`);
    if (box && el !== box && el.matches('img, table, pre')) { const by = r.right - box.getBoundingClientRect().right; if (by > 1 && getComputedStyle(el.parentElement).overflowX === 'visible') add('말풍선 밖', el, -by, `${Math.round(by)}px`); }
  }
  // 대화는 위아래로만 움직여야 한다. 옆으로도 밀리면 가장 멀리 나간 것을 짚는다(표와 코드는 자기 칸 안에서 밀리므로 뺀다).
  for (const list of top.querySelectorAll('.timeline')) {
    const by = list.scrollWidth - list.clientWidth;
    if (by <= 1) continue;
    const scroller = (el) => { let e = el.parentElement; while (e && e !== list && getComputedStyle(e).overflowX === 'visible') e = e.parentElement; return e; };
    const far = [...list.querySelectorAll('*')].filter((el) => scroller(el) === list).map((el) => [el, el.getBoundingClientRect().right]).sort((a, b) => b[1] - a[1])[0];
    add('대화 넘침', far?.[0] ?? list, -by, `${by}px`);
  }
  // 5. 말줄임으로 이름이나 미리보기가 많이 잘림, 6. 표 칸이 좁아 낱말이 글자로 쪼개짐.
  for (const el of top.querySelectorAll('h1, h2, .room-name, .name, .preview, .inline-preview')) {
    const enough = el.matches('.preview, .inline-preview') ? 0.5 : 0.8;   // 이름은 대부분 보여야 한다
    if (seen(el) && getComputedStyle(el).textOverflow === 'ellipsis' && el.clientWidth < el.scrollWidth * enough) add('이름 잘림', el, el.clientWidth / el.scrollWidth, `${Math.round((el.clientWidth / el.scrollWidth) * 100)}%만 보임 「${textOf(el).slice(0, 24)}」`);
  }
  for (const cell of top.querySelectorAll('td, th')) {
    const range = document.createRange(); range.selectNodeContents(cell);
    const lines = new Set([...range.getClientRects()].map((r) => Math.round(r.top))).size, text = cell.textContent.trim();
    // 띄어쓰기에서 바뀐 줄은 정상. 낱말 수보다 줄이 많으면 낱말이 쪼개진 것이다.
    if (lines > text.split(/\s+/).length && text.length / lines < 4) add('표 쪼개짐', cell, text.length / lines, `「${text.slice(0, 16)}」 ${text.length}자가 ${lines}줄`);
  }
  return [...found.values()];
}

async function audit(opts) {
  await withScenes(opts, async ({chrome, base, jobs, themes}) => {
    const rows = new Map();
    const failed = await run(chrome, jobs, async (page, job) => {
      await open(page, `${base}?scene=${job.scene}&theme=${themes[0]}`, sizeOf(job.size));
      for (const theme of themes) {
        await show(page, job.scene, theme);
        for (const item of await call(page, auditPage)) {
          const key = `${item.kind}|${item.where}`, row = rows.get(key) ?? {kind: item.kind, where: item.where, score: Infinity, detail: '', themes: new Set(), sizes: new Set(), scenes: new Set()};
          if (item.score < row.score) { row.score = item.score; row.detail = item.detail; }
          row.themes.add(theme); row.sizes.add(job.size); row.scenes.add(job.scene); rows.set(key, row);
        }
      }
    }, Number(opts.tabs) || 3);
    const table = [...rows.values()].map((r) => ({...r, themes: THEMES.filter((t) => r.themes.has(t)), sizes: [...r.sizes].sort(), scenes: [...r.scenes].sort()})).sort((a, b) => a.kind.localeCompare(b.kind) || a.score - b.score);
    if (typeof opts.out === 'string') writeFileSync(resolve(opts.out), JSON.stringify(table, null, 1));
    let kind = '';
    for (const row of table) {
      if (row.kind !== kind) { kind = row.kind; console.log(`\n[${kind}] ${table.filter((r) => r.kind === kind).length}곳`); }
      console.log(`  ${row.where} — 가장 나쁜 값 ${row.detail} · 테마 ${row.themes.join('/')} · ${row.sizes.join('/')} · 장면 ${row.scenes.length}개(${row.scenes.slice(0, 3).join(', ')}${row.scenes.length > 3 ? ' …' : ''})`);
    }
    console.log(`\n모두 ${table.length}곳 · 본 화면 ${jobs.length * themes.length}개 · 실패 ${failed.length}`);
    for (const line of failed) console.log(`  실패 ${line}`);
    if (failed.length) process.exitCode = 1;
  });
}

const escape = (s) => String(s).replace(/[&<>"]/g, (c) => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;'}[c]));
/** 여러 장을 한 장으로. cells = [{file, label}], 한 줄에 columns 개. 긴 변이 1990px 을 넘지 않게 줄인다. */
function sheetHtml(title, cells, columns, [width, height]) {
  const gap = 12, label = 26, head = 40, rows = Math.ceil(cells.length / columns);
  const fit = Math.min(1, (1990 - gap * (columns + 1)) / columns / width, (1990 - head - rows * (label + gap)) / rows / height);
  const w = Math.floor(width * fit), h = Math.floor(height * fit);
  return {width: columns * (w + gap) + gap, height: head + rows * (h + label + gap),
    html: `<!doctype html><meta charset="utf-8"><style>*{margin:0;box-sizing:border-box}body{background:#808080;color:#fff;font:600 15px/26px system-ui,"Noto Sans KR",sans-serif;padding:0 ${gap}px}h1{font-size:18px;line-height:${head}px;font-weight:700}main{display:grid;grid-template-columns:repeat(${columns},${w}px);gap:0 ${gap}px}figure{height:${h + label + gap}px}img{display:block;width:${w}px;height:${h}px}</style><h1>${escape(title)}</h1><main>${cells.map((c) => `<figure><figcaption>${escape(c.label)}</figcaption><img src="${c.file ? pathToFileURL(c.file) : 'data:,'}"></figure>`).join('')}</main><script>Promise.all([...document.images].map(i=>i.decode().catch(()=>0))).then(()=>{document.body.dataset.ready='1'})</script>`};
}
const parse = (dir) => readdirSync(dir).filter((f) => /^[a-z]+__\w+__\w+\.png$/.test(f)).map((f) => { const [scene, size, theme] = basename(f, '.png').split('__'); return {scene, size, theme, file: join(dir, f)}; });
const captionsOf = (dir) => { try { return JSON.parse(readFileSync(join(dir, 'captions.json'), 'utf8')); } catch { return {}; } };

async function sheets(out, jobs) {
  mkdirSync(out, {recursive: true});
  const temp = mkdtempSync(join(tmpdir(), 'hande-sheets-')), chrome = await startChrome();
  try {
    const failed = await run(chrome, jobs, async (page, job) => {
      const sheet = sheetHtml(job.title, job.cells, job.columns, job.size);
      const html = join(temp, `${job.name}.html`);
      writeFileSync(html, sheet.html);
      await open(page, pathToFileURL(html).href, [sheet.width, sheet.height, false]);
      await capture(page, join(out, `${job.name}.png`), {x: 0, y: 0, width: sheet.width, height: sheet.height});
    }, 2);
    console.log(`모음 ${jobs.length - failed.length}장 · 실패 ${failed.length} → ${out}`);
    for (const line of failed) console.log(`  실패 ${line}`);
    if (failed.length) process.exitCode = 1;
  } finally { await chrome.close(); rmSync(temp, {recursive: true, force: true}); }
}

async function sheet(opts) {
  const dir = need(opts, 'in'), captions = captionsOf(dir), groups = new Map();
  for (const shot of parse(dir)) { const key = `${shot.scene}__${shot.size}`; if (!groups.has(key)) groups.set(key, []); groups.get(key).push(shot); }
  const rank = (theme) => { const at = THEMES.indexOf(theme); return at < 0 ? 99 : at; };
  await sheets(need(opts, 'out'), [...groups].map(([name, shots]) => {
    const {scene, size} = shots[0], dims = sizeOf(size);
    return {name, size: dims, columns: dims[0] < 700 ? 4 : 2, title: `${captions[scene] ?? scene} (${size})`,
      cells: shots.sort((a, b) => rank(a.theme) - rank(b.theme)).map((s) => ({file: s.file, label: THEME_LABEL[s.theme] ?? s.theme}))};
  }));
}

async function compare(opts) {
  const before = parse(need(opts, 'before')), captions = {...captionsOf(need(opts, 'before')), ...captionsOf(need(opts, 'after'))};
  const key = (s) => `${s.scene}__${s.size}__${s.theme}`, old = new Map(before.map((s) => [key(s), s]));
  const only = list(opts.scenes, null);
  const jobs = parse(need(opts, 'after')).filter((s) => old.has(key(s)) && (!only || only.includes(s.scene))).map((s) => ({name: key(s), size: sizeOf(s.size), columns: 2,
    title: `${captions[s.scene] ?? s.scene} (${s.size}) — ${THEME_LABEL[s.theme] ?? s.theme}`, cells: [{file: old.get(key(s)).file, label: '전'}, {file: s.file, label: '후'}]}));
  if (!jobs.length) throw new Error('두 폴더에 이름이 같은 화면이 없습니다.');
  await sheets(need(opts, 'out'), jobs);
}

/** 그림 여러 벌을 파일 하나로 — 테마와 크기를 눌러 바꾸고, 그림을 누르면 원래 크기로 본다. 그림은 webp 로 줄여 안에 넣는다. */
async function board(opts) {
  if (typeof opts.sets !== 'string') throw new Error('--sets "이름=폴더,이름=폴더" 가 필요합니다');
  const out = need(opts, 'out'), only = list(opts.scenes, null);
  const sets = opts.sets.split(',').map((part) => { const at = part.indexOf('='); if (at < 1) throw new Error(`이름=폴더 꼴이 아닙니다: ${part}`); return {label: part.slice(0, at).trim(), dir: resolve(part.slice(at + 1).trim())}; });
  const captions = Object.assign({}, ...sets.map((set) => captionsOf(set.dir)));
  const shots = sets.flatMap((set, at) => parse(set.dir).filter((s) => !only || only.includes(s.scene)).map((s) => ({...s, at})));
  if (!shots.length) throw new Error('찍은 그림이 없습니다.');
  const order = (values, wanted) => [...new Set(values)].sort((a, b) => (wanted.indexOf(a) + 1 || 99) - (wanted.indexOf(b) + 1 || 99));
  const scenes = order(shots.map((s) => s.scene), Object.keys(captions)), sizes = order(shots.map((s) => s.size), ['pc', 'phone']), themes = order(shots.map((s) => s.theme), THEMES);
  const temp = mkdtempSync(join(tmpdir(), 'hande-board-')), chrome = await startChrome(), pictures = {};
  try {
    writeFileSync(join(temp, 'blank.html'), '<!doctype html><body data-ready="1">');
    const failed = await run(chrome, shots.map((s) => ({...s, name: basename(s.file)})), async (page, shot) => {
      if (!page.blank) { await open(page, pathToFileURL(join(temp, 'blank.html')).href, SIZES.pc); page.blank = true; }
      const data = await call(page, async (src) => { const i = new Image(); i.src = src; await i.decode(); const c = document.createElement('canvas'); c.width = i.naturalWidth; c.height = i.naturalHeight; c.getContext('2d').drawImage(i, 0, 0); return c.toDataURL('image/webp', 0.8); }, pathToFileURL(shot.file).href);
      ((pictures[`${shot.scene}|${shot.size}|${shot.theme}`] ??= []))[shot.at] = data;
    }, 2);
    if (failed.length) throw new Error(failed.join('\n'));
  } finally { await chrome.close(); rmSync(temp, {recursive: true, force: true}); }
  const pick = (name, values, label) => `<fieldset>${values.map((v, i) => `<label><input type="radio" name="${name}" value="${escape(v)}"${i ? '' : ' checked'}>${escape(label(v))}</label>`).join('')}</fieldset>`;
  const title = typeof opts.title === 'string' ? opts.title : '한데 화면';
  const notes = typeof opts.notes === 'string' ? `<section class="notes">${readFileSync(resolve(opts.notes), 'utf8')}</section>` : '';
  const data = JSON.stringify({sets: sets.map((s) => s.label), scenes: scenes.map((s) => [s, captions[s] ?? s]), pictures}).replace(/</g, '\\u003c');
  writeFileSync(out, `<!doctype html><html lang="ko"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${escape(title)}</title>
<style>*{box-sizing:border-box;margin:0}body{font:16px/1.5 system-ui,"Noto Sans KR",sans-serif;background:#707070;color:#fff}header{position:sticky;top:0;z-index:1;background:#222;padding:8px 14px;display:flex;flex-wrap:wrap;gap:6px 18px;align-items:center}h1{font-size:17px}fieldset{border:0;padding:0;display:flex;flex-wrap:wrap;gap:4px}label{padding:7px 13px;border:1px solid #888;border-radius:6px;cursor:pointer}label:has(:checked){background:#fff;color:#111}label:focus-within{outline:3px solid #8cf}input{position:absolute;opacity:0}main{display:grid;gap:22px 18px;padding:16px;grid-template-columns:repeat(auto-fill,minmax(min(100%,calc(var(--w)*var(--n))),1fr))}h2{font-size:15px;margin-bottom:6px}h2 small{font-weight:400;opacity:.75}.row{display:flex;gap:10px;overflow-x:auto}.row.wide{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:14px}@media(max-width:899px){.row.wide{grid-template-columns:minmax(0,1fr)}}figure{flex:1 0 min(var(--w),86vw)}figcaption{font-size:14px;font-weight:600}img{display:block;width:100%;cursor:zoom-in}dialog{border:0;padding:0;margin:auto;max-width:100vw;max-height:100vh;overflow:auto;background:#000}dialog img{width:auto;cursor:zoom-out}.notes{background:#fff;color:#1a1a1a;padding:16px;display:grid;gap:20px;grid-template-columns:repeat(auto-fit,minmax(min(100%,300px),1fr))}.notes :is(h2,h3){font-size:17px;margin:0 0 6px}.notes :is(p,ul,ol){margin:0 0 8px}.notes :is(ul,ol){padding-left:20px}</style>
<header><h1>${escape(title)}</h1>${pick('size', sizes, (v) => ({pc: 'PC', phone: '폰'}[v] ?? v))}${pick('theme', themes, (v) => THEME_LABEL[v] ?? v)}</header>${notes}<main></main><dialog><img alt=""></dialog>
<script>const D=${data};const main=document.querySelector('main'),dialog=document.querySelector('dialog'),value=(n)=>document.querySelector('[name='+n+']:checked').value,make=(t,p={},...c)=>{const e=Object.assign(document.createElement(t),p);e.append(...c);return e};
function draw(){const size=value('size'),theme=value('theme');main.style.setProperty('--w',size==='phone'?'300px':'620px');main.style.setProperty('--n',D.sets.length);main.replaceChildren(...D.scenes.flatMap(([id,caption])=>{const row=D.pictures[id+'|'+size+'|'+theme];if(!row)return[];return[make('section',{},make('h2',{},caption+' ',make('small',{textContent:id})),make('div',{className:size!=='phone'&&D.sets.length>1?'row wide':'row'},...D.sets.map((label,i)=>make('figure',{},...(D.sets.length>1?[make('figcaption',{textContent:label})]:[]),row[i]?make('img',{src:row[i],alt:label+' '+caption,onclick(){dialog.firstElementChild.src=this.src;dialog.showModal()}}):'없음'))))]}))}
document.querySelector('header').onchange=draw;dialog.onclick=()=>dialog.close();draw();</script></html>`);
  console.log(`${sets.length}벌 · 장면 ${scenes.length} · 그림 ${shots.length}장 → ${out} (${(readFileSync(out).length / 1048576).toFixed(1)}MB)`);
}

async function serve(opts) {
  const {port} = await startServer(webOf(opts));
  console.log(`http://127.0.0.1:${port}/__scenes__/scenes.html?scene=work&theme=night\n끝내려면 Ctrl+C`);
}

/** 고쳐 그리기 확인: 같은 방의 장면을 이어 그려도 새로 그린 것과 같은지. */
async function patch(opts) {
  await withScenes(opts, async ({chrome, base}) => {
    const page = await chrome.page();
    await open(page, `${base}?scene=work&theme=night`, SIZES.pc);
    const {pairs, problems} = await evaluate(page, 'handePatch("night")');
    for (const p of problems) console.log(`  ${p.from} → ${p.to}\n    새로 그리면  ${p.want}\n    고쳐 그리면  ${p.got}`);
    console.log(`이어 그리기 ${pairs}쌍 · 다름 ${problems.length}`);
    if (problems.length) process.exitCode = 1;
  });
}

const [command, ...rest] = process.argv.slice(2);
const commands = {shoot, sheet, compare, board, audit, patch, serve};
try {
  if (!commands[command]) throw new Error(`명령: ${Object.keys(commands).join(' · ')}\n쓰는 법은 이 파일 맨 위에 있습니다.`);
  await commands[command](options(rest));
} catch (error) { console.error(error.message); process.exitCode = 2; }
