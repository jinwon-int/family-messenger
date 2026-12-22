import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { SHELL_ASSETS } from '../sw-policy.js';

// 배포본을 실제로 만들어(build.sh), 화면이 부르는 파일이 빠짐없이 들어 있는지 본다.
// JS 모듈은 modulepreload.test.mjs 가 보지만, CSS 가 부르는 글꼴 · index.html 의 아이콘은 빠져도 404 로 조용히 지나간다(#1174).
const web = fileURLToPath(new URL('..', import.meta.url));
const read = (name) => readFileSync(join(web, name), 'utf8');
const strip = (path) => path.replace(/^\.\//, '').replace(/\?.*$/, '');

const temp = mkdtempSync(join(tmpdir(), 'hande-build-'));
const pkg = join(temp, 'pkg'), out = join(temp, 'out');
test.after(() => rmSync(temp, { recursive: true, force: true }));

mkdirSync(pkg);
for (const name of ['family_mls_browser_experiment.js', 'family_mls_browser_experiment_bg.wasm', 'custody.js']) writeFileSync(join(pkg, name), '');
execFileSync('bash', [join(web, 'build.sh'), pkg, out], { stdio: 'pipe' });
const deployed = (path) => existsSync(join(out, strip(path)));

test('styles.css 가 부르는 파일(글꼴)은 저장소 안의 것이고, 배포본과 서비스 워커 셸에 있다', () => {
  const files = [...read('styles.css').matchAll(/url\((['"]?)([^'")]+)\1\)/g)].map((m) => m[2]).filter((url) => !url.startsWith('data:'));
  assert.ok(files.includes('./fonts/HandeSans-KS.woff2'));
  for (const file of files) {
    assert.match(file, /^\.\//, `${file}: 바깥 자원을 부르지 않는다(CSP default-src none)`);
    assert.ok(deployed(file), `build.sh: ${file}`);
    assert.ok(SHELL_ASSETS.includes(file), `SHELL_ASSETS: ${file}`);
  }
});

test('글꼴은 라이선스와 함께 배포한다(OFL 1.1)', () => {
  assert.ok(deployed('./fonts/OFL.txt'));
  assert.match(readFileSync(join(out, 'fonts/OFL.txt'), 'utf8'), /Reserved Font Name Pretendard/);
  assert.equal(readFileSync(join(out, 'fonts/HandeSans-KS.woff2')).toString('latin1', 0, 4), 'wOF2');
});

test('index.html · 매니페스트 · 서비스 워커 셸이 가리키는 파일이 모두 배포본에 있다', () => {
  const html = [...read('index.html').matchAll(/(?:href|src)="(\.\/[^"]+)"/g)].map((m) => m[1]);
  const icons = JSON.parse(read('manifest.webmanifest')).icons.map((icon) => icon.src);
  assert.ok(html.length > 40 && icons.length >= 3);
  for (const path of [...html, ...icons, ...SHELL_ASSETS.filter((asset) => asset !== './')]) assert.ok(deployed(path), path);
});

test('도구와 시험은 배포하지 않는다', () => {
  for (const name of ['tools', 'tests', 'README.md', 'build.sh']) assert.ok(!existsSync(join(out, name)), name);
});
