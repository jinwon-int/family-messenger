// attachment-view.js: 받은 첨부의 미리보기 판별 상한·내용 기반 이미지 판별·저장 파일명 (pure node:test).
// 2026-10-20 family seq 372 — iPhone 사진 3,278,613바이트가 PC 크롬에서 "파일 · attachment-372.bin" 으로
// 보인 회귀: 미리보기 상한(옛 2 MiB)이 첨부 한도(5 MiB, #364)보다 낮았다.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {imageType, shouldPreview, downloadSpec, IMAGE_PREVIEW_MAX, INERT_TYPE,
  mediaDims, mediaBoxStyle, pendingMedia, dimsAgree, MEDIA_MAX_WIDTH_PX, MEDIA_MAX_HEIGHT_PX} from '../attachment-view.js';
import {readFileSync} from 'node:fs';
import {MAX_ATTACHMENT} from '../relay-attachments.js';

const head = (...bytes) => { const b = new Uint8Array(16); b.set(bytes); return b; };
const JPEG = head(0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46, 0x00);
const PNG = head(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a);
const GIF = head(0x47, 0x49, 0x46, 0x38, 0x39, 0x61);
const WEBP = head(0x52, 0x49, 0x46, 0x46, 0x10, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50);
const HEIC = head(0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63);   // ftypheic

test('imageType: 래스터 이미지 4종만 내용으로 판별, HEIC·텍스트·짧은 바이트는 null', () => {
  assert.equal(imageType(JPEG), 'image/jpeg');
  assert.equal(imageType(PNG), 'image/png');
  assert.equal(imageType(GIF), 'image/gif');
  assert.equal(imageType(WEBP), 'image/webp');
  assert.equal(imageType(HEIC), null);
  assert.equal(imageType(new TextEncoder().encode('hello, not an image at all')), null);
  assert.equal(imageType(new Uint8Array([0xff, 0xd8, 0xff])), null);   // < 12 bytes
  assert.equal(imageType(null), null);
});

test('shouldPreview: 20 MiB(#499 결정 ③)까지 — v1 한도(5 MiB) 사진·3.1 MiB 사진(seq 372)·file-v2 원본 사진은 판별 대상, 상한 초과·본체 없음·텍스트는 제외', () => {
  assert.equal(IMAGE_PREVIEW_MAX, 20 * 1024 * 1024);
  assert.ok(IMAGE_PREVIEW_MAX >= MAX_ATTACHMENT, 'v1 첨부 한도보다 낮으면 v1 사진이 파일 행이 된다(seq 372 회귀)');
  const load = async () => JPEG;
  assert.equal(shouldPreview({kind: 'attachment', size: 3_278_613, load}), true);
  assert.equal(shouldPreview({kind: 'attachment', size: MAX_ATTACHMENT, load}), true);
  assert.equal(shouldPreview({kind: 'attachment', size: MAX_ATTACHMENT + 1, load}), true, 'file-v2 원본 사진(5 MiB 초과)도 그린다');
  assert.equal(shouldPreview({kind: 'attachment', size: 12_582_912, load}), true);
  assert.equal(shouldPreview({kind: 'attachment', size: IMAGE_PREVIEW_MAX, load}), true);
  assert.equal(shouldPreview({kind: 'attachment', size: IMAGE_PREVIEW_MAX + 1, load}), false, '20 MiB 초과는 파일 행(다운로드)');
  assert.equal(shouldPreview({kind: 'attachment', size: 50 * 1024 * 1024, load}), false);
  assert.equal(shouldPreview({kind: 'attachment', size: 100, load: null}), false);
  assert.equal(shouldPreview({kind: 'text', size: 100, load}), false);
  assert.equal(shouldPreview({kind: 'attachment', size: -1, load}), false);
  assert.equal(shouldPreview(null), false);
});

test('downloadSpec: 판별된 이미지는 확장자+MIME, 그 밖은 attachment-<seq>.bin + 불활성 MIME', () => {
  assert.deepEqual(downloadSpec(372, 'image/jpeg'), {name: 'attachment-372.jpg', type: 'image/jpeg'});
  assert.deepEqual(downloadSpec(7, 'image/png'), {name: 'attachment-7.png', type: 'image/png'});
  assert.deepEqual(downloadSpec(8, 'image/gif'), {name: 'attachment-8.gif', type: 'image/gif'});
  assert.deepEqual(downloadSpec(9, 'image/webp'), {name: 'attachment-9.webp', type: 'image/webp'});
  assert.deepEqual(downloadSpec(372, null), {name: 'attachment-372.bin', type: INERT_TYPE});
  // 발신자가 주장하는 MIME 은 들어올 길이 없지만, 목록 밖 값은 무엇이든 불활성으로 떨어진다.
  assert.deepEqual(downloadSpec(10, 'text/html'), {name: 'attachment-10.bin', type: INERT_TYPE});
  assert.deepEqual(downloadSpec(11, 'image/svg+xml'), {name: 'attachment-11.bin', type: INERT_TYPE});
  assert.deepEqual(downloadSpec(null, 'image/jpeg'), {name: 'attachment-x.jpg', type: 'image/jpeg'});
  assert.deepEqual(downloadSpec(undefined, null), {name: 'attachment-x.bin', type: INERT_TYPE});
});

test('downloadSpec: a safe file-v2 name replaces the generated one, MIME stays sniffed/inert (#499)', async () => {
  const {downloadSpec, INERT_TYPE} = await import('../attachment-view.js');
  assert.deepEqual(downloadSpec(5, 'image/png', '사진.png'), {name: '사진.png', type: 'image/png'});
  assert.deepEqual(downloadSpec(5, null, 'report.html'), {name: 'report.html', type: INERT_TYPE}, 'sender name never sets the MIME');
  for (const bad of [null, '', '.env', 'a/b', 'a\\b', 'x\u0001y']) assert.equal(downloadSpec(5, null, bad).name, 'attachment-5.bin', String(bad));
});

// ---- #647 ①: 설명자 w/h 로 사진 상자 크기를 디코드 전에 정한다 ----

test('mediaDims: 둘 다 1~20000 정수일 때만 힌트', () => {
  assert.deepEqual(mediaDims({w: 4032, h: 3024}), {w: 4032, h: 3024});
  assert.deepEqual(mediaDims({w: 1, h: 20000, extra: 1}), {w: 1, h: 20000}, 'extra keys dropped');
  for (const bad of [null, undefined, {}, {w: 10}, {w: 0, h: 5}, {w: 5, h: 20001}, {w: 1.5, h: 2}, {w: '10', h: 10}, {w: -1, h: 3}]) {
    assert.equal(mediaDims(bad), null, JSON.stringify(bad));
  }
});

test('mediaBoxStyle: CSS 사진 상자(330 × 440px)와 같은 맞춤 — 가로·세로·정사각·극단 비·작은 사진', () => {
  assert.equal(mediaBoxStyle({w: 4032, h: 3024}), 'width: min(4032px, 330px, 72vw, 586.667px); aspect-ratio: 4032 / 3024; height: auto;', 'landscape: width-bound');
  assert.equal(mediaBoxStyle({w: 3024, h: 4032}), 'width: min(3024px, 330px, 72vw, 330px); aspect-ratio: 3024 / 4032; height: auto;', 'portrait: 330 × 440, both bounds meet');
  assert.equal(mediaBoxStyle({w: 1000, h: 2000}), 'width: min(1000px, 330px, 72vw, 220px); aspect-ratio: 1000 / 2000; height: auto;', 'taller than 3:4: height-bound');
  assert.equal(mediaBoxStyle({w: 1000, h: 1000}), 'width: min(1000px, 330px, 72vw, 440px); aspect-ratio: 1000 / 1000; height: auto;');
  assert.match(mediaBoxStyle({w: 100, h: 20000}), /min\(100px, 330px, 72vw, 2\.2px\)/, 'a very tall strip stays inside 440px');
  assert.match(mediaBoxStyle({w: 120, h: 80}), /min\(120px, /, 'small photos are not enlarged (same as max-width/max-height)');
  assert.equal(mediaBoxStyle(null), null, 'no hint → natural size as before');
  assert.equal(mediaBoxStyle({w: 0, h: 1}), null);
});

test('mediaBoxStyle 상수가 styles.css 의 사진 상자와 같다 — 폭 상한은 감싼 버튼에, 사진은 100%(좁은 칸에서도 말풍선 안)', () => {
  const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
  const rule = (selector) => css.match(new RegExp(`^\\.bubble \\.body\\.media ${selector} \\{([^}]*)\\}`, 'm'))?.[1] ?? '';
  assert.match(rule('\\.media-open'), new RegExp(`max-width: ${MEDIA_MAX_WIDTH_PX}px;`));
  assert.match(rule('img'), new RegExp(`max-width: 100%; max-height: ${MEDIA_MAX_HEIGHT_PX}px;`), 'vw 로 적으면 파일 칸이 열린 좁은 대화에서 말풍선 밖으로 나간다');
  assert.match(rule('\\.media-placeholder'), new RegExp(`max-width: min\\(${MEDIA_MAX_WIDTH_PX}px, 100%\\); max-height: ${MEDIA_MAX_HEIGHT_PX}px;`));
});

test('pendingMedia: 크기를 아는 사진을 불러오는 동안만 사진 자리', () => {
  const base = {kind: 'attachment', image: null, previewFailed: false, previewBusy: true, dims: {w: 3, h: 4}};
  assert.equal(pendingMedia(base), true);
  assert.equal(pendingMedia({...base, dims: null}), false, 'legacy: file row while loading, as before');
  assert.equal(pendingMedia({...base, previewBusy: false}), false, 'done and not an image → file row');
  assert.equal(pendingMedia({...base, previewFailed: true}), false, 'failed → file row with retry');
  assert.equal(pendingMedia({...base, image: {url: 'blob:x'}}), false, 'loaded → the img');
  assert.equal(pendingMedia({...base, kind: 'text'}), false);
  assert.equal(pendingMedia(null), false);
});

test('dimsAgree: 디코드한 비가 힌트와 2% 안이면 고정 크기 유지, 아니면 푼다', () => {
  assert.equal(dimsAgree({w: 3024, h: 4032}, 3024, 4032), true);
  assert.equal(dimsAgree({w: 3024, h: 4032}, 300, 401), true, 'rounding');
  assert.equal(dimsAgree({w: 4032, h: 3024}, 3024, 4032), false, 'a wrong (unrotated) hint');
  assert.equal(dimsAgree(null, 10, 10), true, 'no hint → nothing to undo');
  assert.equal(dimsAgree({w: 3, h: 4}, 0, 0), true, 'not decoded yet');
});

test('pdfType (#697): 앞 5바이트가 정확히 %PDF- 일 때만 — 앞 공백·<html>%PDF·하이픈 없음·짧은 바이트는 아님', async () => {
  const {pdfType, contentType, PDF_TYPE} = await import('../attachment-view.js');
  const enc = (t) => new TextEncoder().encode(t);
  assert.equal(PDF_TYPE, 'application/pdf');
  assert.equal(pdfType(enc('%PDF-1.7\n%âãÏÓ')), 'application/pdf');
  assert.equal(pdfType(enc('%PDF-')), 'application/pdf');
  assert.equal(pdfType(enc(' %PDF-1.7')), null, '앞 공백');
  assert.equal(pdfType(enc('<html>%PDF-1.7')), null);
  assert.equal(pdfType(enc('%PDF')), null, '하이픈 없음(4바이트)');
  assert.equal(pdfType(enc('%PDF 1.7')), null, '하이픈 자리가 공백');
  assert.equal(pdfType(enc('%pdf-1.7')), null, '소문자');
  assert.equal(pdfType(null), null);
  assert.equal(pdfType(new Uint8Array()), null);
  // contentType: 사진이 먼저, 그다음 PDF, 그 밖 null
  assert.equal(contentType(JPEG_LIKE()), 'image/jpeg');
  assert.equal(contentType(enc('%PDF-1.4 ......')), 'application/pdf');
  assert.equal(contentType(enc('hello, plain text bytes')), null);
});

test('downloadSpec (#697): PDF 는 attachment-<seq>.pdf + application/pdf, file-v2 이름이 오면 이름만 바뀌고 MIME 은 판별값', async () => {
  const {downloadSpec} = await import('../attachment-view.js');
  assert.deepEqual(downloadSpec(42, 'application/pdf'), {name: 'attachment-42.pdf', type: 'application/pdf'});
  assert.deepEqual(downloadSpec(42, 'application/pdf', '계약서.pdf'), {name: '계약서.pdf', type: 'application/pdf'});
  assert.deepEqual(downloadSpec(42, 'application/x-pdf').type, 'application/octet-stream', '판별하지 않은 MIME 은 불활성');
});

function JPEG_LIKE() { const b = new Uint8Array(16); b.set([0xff, 0xd8, 0xff, 0xe0]); return b; }
