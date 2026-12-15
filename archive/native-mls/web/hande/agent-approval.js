// 허락 카드(#1058) — 에이전트 봇의 `⚠️ 승인 필요 #n` 요청을 말풍선 대신 카드로 그린다(iOS ApprovalCard 와 같은 판정).
// 판정 규칙은 iOS FamilyMLSCore `AgentApproval`(AgentConversation.swift)을 그대로 옮긴 것이다 — 요청·처리 글·사람 답장의 모양과
// 상태(open · answered · allowed · denied · closed) 계산이 같아야 세 앱의 카드가 같은 상태를 보인다.
// 버튼은 손으로 치는 것과 똑같은 「승인 n」/「거절 n」 글을 평소 전송 경로로 보낼 뿐이다(봇·서버·와이어 변경 없음).
// 상태는 저장하지 않고 매 paint 타임라인에서 다시 센다.
//
// 순수 함수(DOM 없음) — node --test 로 검증한다.

const HEAD = '승인 필요 #';
const RESOLVED = '승인 #';
const LABELS = ['대상', '내용', '영향'];
const FIELD = { 대상: 'target', 내용: 'detail', 영향: 'impact' };
/** 사람 답장 머리말(봇 parse_approval_reply 와 같은 모양): 승인·approve = 허락, 거절·deny = 거절. */
const REPLY_WORDS = [['승인', true], ['거절', false], ['approve', true], ['deny', false]];

/** 글 앞쪽의 ASCII 숫자 → 양의 안전 정수, 없거나 너무 크면 null. 나머지 글도 돌려준다. */
function leadingNumber(text) {
  const m = /^[0-9]+/.exec(text);
  if (!m) return null;
  const n = Number(m[0]);
  return Number.isSafeInteger(n) ? { n, rest: text.slice(m[0].length) } : null;
}

/** iOS `.whitespaces` 와 같은 범위(스페이스·탭)만 양끝에서 지운다 — 줄바꿈은 줄 나누기가 이미 처리했다. */
const trimSpaces = (s) => s.replace(/^[ \t]+|[ \t]+$/g, '');

/**
 * `⚠️ 승인 필요 #n: <요약>\n[대상: …\n내용: …\n영향: …\n]답장: 「승인 n」 또는 「거절 n」 (owner 만)` → 요청, 아니면 null.
 * 3줄(#619, 봇이 방 명령에만 보낸다)은 첫 줄 바로 다음부터 `답장:` 줄 전까지에서만 읽고, 같은 머리말이 두 번 오면 처음 것, 빈 값은 없는 것.
 * @returns {null | {number: number, summary: string, target: string|null, detail: string|null, impact: string|null, structured: boolean}}
 */
export function approvalRequest(body) {
  const text = String(body ?? '');
  const at = text.indexOf(HEAD);
  if (at < 0) return null;
  const head = leadingNumber(text.slice(at + HEAD.length));
  if (!head) return null;
  let after = head.rest;
  if (after.startsWith(':')) after = after.slice(1);
  const lines = after.split('\n');
  const fields = { target: null, detail: null, impact: null };
  for (const line of lines.slice(1)) {
    const t = trimSpaces(line);
    if (t.startsWith('답장:')) break;
    for (const label of LABELS) {
      const key = FIELD[label];
      if (t.startsWith(`${label}:`) && fields[key] === null) {
        const value = trimSpaces(t.slice(label.length + 1));
        if (value) fields[key] = value;
      }
    }
  }
  const structured = fields.target !== null || fields.detail !== null || fields.impact !== null;
  return { number: head.n, summary: trimSpaces(lines[0] ?? ''), ...fields, structured };
}

/** 봇의 처리 글 `승인 #n: 허용했습니다.` / `승인 #n: 거절했습니다.` → {number, allowed}, 아니면 null. */
export function approvalResolution(body) {
  const t = String(body ?? '').trim();
  if (!t.startsWith(RESOLVED)) return null;
  const head = leadingNumber(t.slice(RESOLVED.length));
  if (!head) return null;
  if (head.rest.includes('허용')) return { number: head.n, allowed: true };
  if (head.rest.includes('거절')) return { number: head.n, allowed: false };
  return null;
}

/** 사람이 보낸 답장 `승인 n` / `거절 n`(`#` 허용, approve/deny 도) → {number, allowed}, 아니면 null. 글 전체가 그 모양이어야 한다. */
export function approvalReply(body) {
  const t = String(body ?? '').trim();
  const lower = t.toLowerCase();
  for (const [word, allowed] of REPLY_WORDS) {
    if (!lower.startsWith(word)) continue;
    let rest = t.slice(word.length).trim();
    if (rest.startsWith('#')) rest = rest.slice(1);
    if (!/^[0-9]+$/.test(rest)) continue;
    const n = Number(rest);
    if (Number.isSafeInteger(n) && n > 0) return { number: n, allowed };
  }
  return null;
}

/**
 * 방 목록 「답변 필요」·도크 한 줄의 내용(#954 4번): 3줄 요청이면 `내용:` 줄, 아니면 머리줄 요약. 공유 벡터 `agent-approval-vectors.json` `turns` 의 `label`.
 * @param {ReturnType<typeof approvalRequest>} req
 */
export function approvalLabel(req) {
  return req?.detail ?? req?.summary ?? '';
}

/** 카드의 「허락」·「거절」 버튼이 보내는 글 — 손으로 친 답장과 같다(iOS Strings.approvalReply). */
export function composeApprovalReply(number, allow) {
  return allow ? `승인 ${number}` : `거절 ${number}`;
}

/**
 * 타임라인의 요청 글 위치 → 상태. iOS `AgentApproval.states` 와 같다:
 * - 에이전트 글: 요청이면 열고(같은 번호의 이전 요청은 closed), 처리 글이면 allowed/denied, 그 밖의 글(일반 답·불확실 안내)은 열린 요청을 모두 닫는다.
 * - 에이전트가 아닌 글: 열린 요청 번호의 「승인 n」/「거절 n」 이면 answered(처리 글을 기다림).
 * 시스템 줄·첨부는 건너뛴다. 에이전트가 아닌 기기가 같은 글을 써도 요청이 아니다.
 * @param {Array<{kind: string, body?: string, isAgent?: boolean}>} entries
 * @returns {Map<number, {state: 'open'|'answered'|'allowed'|'denied'|'closed', allowed: boolean|null, request: ReturnType<typeof approvalRequest>}>}
 */
export function approvalStatesOf(entries) {
  const out = new Map();
  const pending = new Map();   // 번호 → 요청 글 위치
  (Array.isArray(entries) ? entries : []).forEach((e, i) => {
    if (!e || e.kind !== 'text') return;
    if (e.isAgent) {
      const req = approvalRequest(e.body);
      if (req) {
        const old = pending.get(req.number);
        if (old !== undefined) out.set(old, { ...out.get(old), state: 'closed', allowed: null });
        pending.set(req.number, i);
        out.set(i, { state: 'open', allowed: null, request: req });
        return;
      }
      const res = approvalResolution(e.body);
      if (res) {
        const at = pending.get(res.number);
        if (at !== undefined) {
          pending.delete(res.number);
          out.set(at, { ...out.get(at), state: res.allowed ? 'allowed' : 'denied', allowed: res.allowed });
        }
        return;
      }
      // 일반 답장·불확실 안내 = 그 turn 이 끝났다. 열린 요청은 더는 답을 받지 않는다.
      for (const at of pending.values()) out.set(at, { ...out.get(at), state: 'closed', allowed: null });
      pending.clear();
      return;
    }
    const reply = approvalReply(e.body);
    if (!reply) return;
    const at = pending.get(reply.number);
    if (at !== undefined && out.get(at)?.state === 'open') out.set(at, { ...out.get(at), state: 'answered', allowed: reply.allowed });
  });
  return out;
}
