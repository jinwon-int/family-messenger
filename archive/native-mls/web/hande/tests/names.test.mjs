// 고정 이름표 대조(#1047 B-6): 에이전트 · 사람 · 방 · 알림 봇의 이름이 공유 자료와 같은가. 안드로이드 AgentActorsTest · iOS NameTablesTests 도 같은 자료를 본다.
// 여기서 실패하면: 이름을 바꾼 것이면 자료의 `names` 와 세 앱의 표를 함께 고친다.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { agentNames, alertRooms, peopleNames, roomNames, serviceNames } from '../strings.js';

test('이름표: 네 표가 공유 자료 agent-actors-vectors.json 의 names 와 통째로 같다', () => {
  const { names, alert_rooms: alerts } = JSON.parse(readFileSync(new URL('../../../tests/fixtures/agent-actors-vectors.json', import.meta.url), 'utf8'));
  assert.deepEqual(agentNames, names.agents);
  assert.deepEqual(peopleNames, names.people);
  assert.deepEqual(roomNames, names.rooms);
  assert.deepEqual(serviceNames, names.services);
  assert.deepEqual([...alertRooms], alerts, '알림만 오는 방(#1244)');
  for (const id of alerts) assert.ok(Object.hasOwn(roomNames, id), id);
});
