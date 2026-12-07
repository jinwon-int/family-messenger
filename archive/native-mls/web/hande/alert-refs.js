// alert-refs-v1(archive/native-mls/ALERT-REFS-V1.md, 오너 요청 2026-11-07) — 플릿 알림의 `#번호` 를 눌러 원래 알림으로 이동.
// 판정은 세 앱 공통 — 공유 벡터 archive/native-mls/tests/fixtures/alert-refs-vectors.json 과 같아야 한다. 순수 함수(DOM 없음).

/** 플릿 알림 봇 actor(기기 `fleet-bot`). 링크는 이 봇의 글에만 만든다. */
export const FLEET_ACTOR = 'fleet';

const ID_CHAR = /[0-9a-z]/;
const WORD = /[0-9A-Za-z_]/;
const LABEL = /^\[[^\]\n]{1,40}\] /u;   // 라벨 길이 = 코드 포인트(이모지 하나 = 1, iOS·Android 와 같게)

/** 이 기기가 플릿 알림 봇인가(actor = 기기 ID 첫 `-` 앞). */
export function isFleetDevice(device) {
  return String(device ?? '').split('-')[0] === FLEET_ACTOR;
}

/** text[i] 에서 시작하는 번호(`#` + [0-9a-z]{6}, 경계 규칙 §1)면 그 6자, 아니면 null. */
function idAt(text, i) {
  if (text[i] !== '#') return null;
  if (i > 0 && (WORD.test(text[i - 1]) || text[i - 1] === '#')) return null;
  const id = text.slice(i + 1, i + 7);
  if (id.length !== 6 || ![...id].every((c) => ID_CHAR.test(c))) return null;
  if (i + 7 < text.length && WORD.test(text[i + 7])) return null;
  return id;
}

/**
 * 글 → {self, refs}. refs = [{id, start, end}](start·end = JS 문자열 index, `#` 포함) — 자기 번호 자리와 자기 번호와 같은 번호는 뺀다.
 * @param {string} text
 * @returns {{self: string|null, refs: {id: string, start: number, end: number}[]}}
 */
export function parseAlertRefs(text) {
  if (typeof text !== 'string' || text === '') return {self: null, refs: []};
  const label = LABEL.exec(text);
  const at = label ? label[0].length : 0;
  let self = null;
  const own = idAt(text, at);
  if (own !== null && (at + 7 === text.length || text[at + 7] === ' ' || text[at + 7] === '\n')) self = own;
  const refs = [];
  for (let i = 0; i < text.length; i++) {
    if (self !== null && i === at) continue;
    const id = idAt(text, i);
    if (id === null || id === self) continue;
    refs.push({id, start: i, end: i + 7});
    i += 6;
  }
  return {self, refs};
}

/**
 * 노드가 보낸 알림인가 — `[노드 이름] #번호` 머리로 시작하는 글(ccc-node 수신기가 붙인다).
 * 릴레이가 만든 글(회신 확인 · 재통지 · 다이제스트)은 라벨 없이 번호로 시작하므로 여기에 들지 않는다.
 */
export function isNodeAlert(text) {
  return typeof text === 'string' && LABEL.test(text) && parseAlertRefs(text).self !== null;
}

/** 릴레이가 action/critical 알림 끝에 붙이는 ok/hold 선택지 블록(ccc-node `fleet_alerts_outbox.reply_choices`) — 번호 둘이 같아야 한다. */
const REPLY_BLOCK = /\n+\[답변 필요\][^\n]*\n1\. ok ([0-9a-z]{6})\n2\. hold \1[ \t\n]*$/;

/**
 * 플릿 알림을 「복사」·「공유」할 때 쓰는 글: 끝의 ok/hold 선택지 블록을 뗀다 — 그 답은 플릿 알림 방에서만 뜻이 있다.
 * 블록이 없으면 글 그대로, 블록을 떼고 남는 글이 없으면(블록뿐) 글 그대로.
 */
export function alertShareText(text) {
  if (typeof text !== 'string') return '';
  const cut = text.replace(REPLY_BLOCK, '');
  return cut.trim() === '' ? text : cut;
}
