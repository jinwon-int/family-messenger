// #370 relay-app sealed message history — pure parts of ./history-store.js.
// The AEAD itself (custody.js sealRecord/openRecord) and IndexedDB are exercised by the
// browser smoke (archive/native-mls/tests/native_relay_app_smoke.py: reload restores rows,
// raw records carry no plaintext, evict deletes the database).
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {historyAd, historyName, validRow, encodeHeader, decodeHeader, pruneVictims, MAX_ROWS, MAX_BYTES, MAX_TEXT, MAX_BLOB}
  from './history-store.js';

const text = (seq, t = 'hello') => ({seq, sender: 'owner-iphone-1', client: 'owner-iphone-1', kind: 'text', text: t, bytes: []});
const file = (seq, bytes) => ({seq, sender: 'owner-iphone-1', client: '', kind: 'attachment', text: '', bytes});
const s = bytes => new TextDecoder().decode(bytes);

test('history database sits next to the MLS store under its own name', () => {
  assert.equal(historyName('family-mls-synthetic-app-owner-pc'), 'family-mls-synthetic-app-owner-pc-history');
});

test('additional data carries the aux domain and binds part, identity, room and seq', () => {
  const ad = s(historyAd('owner-pc', 'family-acc', 7, 'row'));
  assert.ok(ad.startsWith('family-mls-aux-'), 'session-store sealAux refuses any other domain');
  assert.ok(!ad.startsWith('family-mls-meta-') && !ad.startsWith('family-mls-entry-'));
  assert.equal(ad, 'family-mls-aux-history-v1/row\0owner-pc\0family-acc\x007');
  const variants = [historyAd('owner-pc', 'family-acc', 8, 'row'), historyAd('owner-pc', 'family-acc', 7, 'blob'),
    historyAd('owner-pc', 'family', 7, 'row'), historyAd('owner-pc-2', 'family-acc', 7, 'row')].map(s);
  assert.equal(new Set([ad, ...variants]).size, 5, 'another seq, part, room or device is another AD');
});

test('valid text and attachment rows', () => {
  const t = validRow(text(3, '안녕'));
  assert.deepEqual(t.header, {seq: 3, sender: 'owner-iphone-1', client: 'owner-iphone-1', kind: 'text', text: '안녕', size: 0});
  assert.equal(t.blob, null);
  const f = validRow(file(4, [1, 2, 255]));
  assert.equal(f.header.size, 3);
  assert.deepEqual(Array.from(f.blob), [1, 2, 255]);
});

test('rows outside the contract are refused', () => {
  const bad = [
    null, [], {...text(1), extra: 1}, {...text(1), seq: 0}, {...text(1), seq: 1.5}, {...text(1), sender: 'bad id'},
    {...text(1), client: 'x'.repeat(65)}, {...text(1), kind: 'image'}, {...text(1), bytes: [1]},
    {...text(1), text: 'x'.repeat(MAX_TEXT + 1)}, {...file(1, [1]), text: 'not empty'}, file(1, [256]), file(1, [-1]),
    file(1, [0.5]),
  ];
  for (const row of bad) assert.throws(() => validRow(row), undefined, JSON.stringify(row)?.slice(0, 80));
  assert.throws(() => validRow(file(1, {length: MAX_BLOB + 1})));
});

test('header round trip is bound to its seq', () => {
  const {header} = validRow(text(9, 'round trip'));
  const plain = encodeHeader(header, 1_700_000_000_000);
  const back = decodeHeader(plain, 9);
  assert.deepEqual(back, {...header, received_at: 1_700_000_000_000});
  assert.throws(() => decodeHeader(plain, 10), undefined, 'a header stored under another seq is refused');
  assert.throws(() => decodeHeader(new TextEncoder().encode('{"seq":9}'), 9));
  assert.throws(() => decodeHeader(Uint8Array.of(0xff, 0xfe), 9), undefined, 'not UTF-8');
});

test('retention removes the oldest rows first until both bounds hold', () => {
  const rows = [{seq: 5, bytes: 10}, {seq: 1, bytes: 10}, {seq: 3, bytes: 10}, {seq: 4, bytes: 10}, {seq: 2, bytes: 10}];
  assert.deepEqual(pruneVictims(rows, {maxRows: 10, maxBytes: 1000}), [], 'within bounds');
  assert.deepEqual(pruneVictims(rows, {maxRows: 3, maxBytes: 1000}), [1, 2], 'row cap');
  assert.deepEqual(pruneVictims(rows, {maxRows: 10, maxBytes: 25}), [1, 2, 3], 'byte cap');
  assert.deepEqual(pruneVictims([{seq: 1, bytes: 100}, {seq: 2, bytes: 1}], {maxRows: 10, maxBytes: 50}), [1], 'one big file goes');
  assert.deepEqual(pruneVictims([], {}), []);
  assert.equal(MAX_ROWS, 2000);
  assert.equal(MAX_BYTES, 200 * 1024 * 1024);
});

// #499 file-v2: only the descriptor JSON is kept — never file bytes.
test('file-v2 rows: descriptor text only, bounded, v:2 object, no bytes', async () => {
  const {MAX_DESCRIPTOR} = await import('./history-store.js');
  const desc = JSON.stringify({v: 2, blob: 'a'.repeat(64), size: 10, key: 'k', nonce: 'n'});
  const row = (text, bytes = []) => ({seq: 7, sender: 'owner-iphone-1', client: '', kind: 'file-v2', text, bytes});
  const ok = validRow(row(desc));
  assert.deepEqual(ok.header, {seq: 7, sender: 'owner-iphone-1', client: '', kind: 'file-v2', text: desc, size: 0});
  assert.equal(ok.blob, null);
  for (const [label, bad] of Object.entries({
    'bytes present': row(desc, [1, 2, 3]),
    'not json': row('{'),
    'array': row('[]'),
    'v1': row(JSON.stringify({v: 1})),
    'too large': row(JSON.stringify({v: 2, pad: 'x'.repeat(MAX_DESCRIPTOR)})),
    'text not string': row(5),
  })) assert.throws(() => validRow(bad), /rejected/, label);
  // Existing kinds are unchanged.
  assert.equal(validRow(text(1)).header.kind, 'text');
  assert.equal(validRow(file(2, [1, 2])).header.size, 2);
});

// #943: a backlog fetched at once shared one received_at, so the timeline showed a 01:00
// message at 09:47. Rows may carry the relay's posting time; rows written before do not.
test('posted_at: optional relay posting time on text, attachment and file-v2 rows', () => {
  const at = 1_796_313_606_000;
  const t = validRow({...text(2837, 'notice'), posted_at: at});
  assert.equal(t.header.posted_at, at);
  assert.equal(validRow({...file(5, [1]), posted_at: at}).header.posted_at, at);
  const desc = JSON.stringify({v: 2, blob: 'b'.repeat(64), size: 1, name: 'a.txt', key: 'k', nonce: 'n'});
  assert.equal(validRow({seq: 6, sender: 'owner-iphone-1', client: '', kind: 'file-v2', text: desc, bytes: [], posted_at: at}).header.posted_at, at);
  assert.equal(Object.hasOwn(validRow(text(7)).header, 'posted_at'), false, 'absent stays absent');
  for (const bad of [0, -1, 1.5, '1796313606000', null, Number.MAX_SAFE_INTEGER + 1]) {
    assert.throws(() => validRow({...text(8), posted_at: bad}), /rejected/, String(bad));
  }
});

test('posted_at: header round trip, and pre-#943 headers still decode', () => {
  const at = 1_796_313_606_000;
  const {header} = validRow({...text(9, 'round trip'), posted_at: at});
  const back = decodeHeader(encodeHeader(header, 1_796_343_000_000), 9);
  assert.deepEqual(back, {...header, received_at: 1_796_343_000_000});
  assert.equal(back.posted_at, at);
  const old = decodeHeader(encodeHeader(validRow(text(10)).header, 1_700_000_000_000), 10);
  assert.equal(Object.hasOwn(old, 'posted_at'), false);
  const enc = o => new TextEncoder().encode(JSON.stringify(o));
  const base = {seq: 11, sender: 's', client: '', kind: 'text', text: 'x', size: 0, received_at: 1};
  assert.throws(() => decodeHeader(enc({...base, posted_at: 'soon'}), 11), /rejected/, 'posted_at must be a time');
  assert.throws(() => decodeHeader(enc({...base, extra: 1}), 11), /rejected/, 'unknown keys still refused');
});
