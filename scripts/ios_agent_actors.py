#!/usr/bin/env python3
"""iPhone 앱의 에이전트 목록(빌드 설정 FC_AGENT_ACTORS)이 공유 자료와 같은지 본다(#1047 B-6).

목록에 없는 에이전트는 iPhone 에서 사람으로 보인다 — 에이전트 카드 · 승인 버튼 · 「생각 중」이 나오지 않는다.
코드에 적힌 세 곳은 tests/test_ios_agent_actors.py 가 PR 마다 견준다. 저장소 변수 FC_AGENT_ACTORS 는 배포 빌드에서
그 목록을 덮어쓰는데 PR 시험이 볼 수 없어, 배포 워크플로(native-mls-ios-release.yml)가 이 스크립트로 견준다.

    ios_agent_actors.py "<저장소 변수 값>"    같거나 비어 있으면 0, 다르면 1
"""
import json
from pathlib import Path
import sys

SHARED = Path(__file__).resolve().parents[1]/'archive/native-mls/tests/fixtures/agent-actors-vectors.json'


def difference(value):
    """공유 자료와 다른 점을 글로 돌려준다(같으면 빈 글).

    앱의 AgentRoster 처럼 순서 · 빈칸 · 빈 항목은 보지 않는다. 줄바꿈은 앱이 지우지 않으므로 다른 이름이 된다.
    """
    shared = set(json.loads(SHARED.read_text(encoding='utf-8'))['agent_actors'])
    listed = {item.strip(' \t') for item in value.split(',')} - {''}
    sides = (('빠짐', shared - listed), ('더 있음', listed - shared))
    return ' / '.join(f'{label} {sorted(actors)}' for label, actors in sides if actors)


def main(value):
    if not value:
        print('저장소 변수 FC_AGENT_ACTORS 가 비어 있다 — 워크플로에 적힌 기본값으로 빌드한다.')
        return 0
    found = difference(value)
    if found:
        print(f'::error::저장소 변수 FC_AGENT_ACTORS 가 공유 자료와 다르다: {found}. '
              '저장소 변수와 agent-actors-vectors.json 가운데 낡은 쪽을 고친 뒤 다시 실행한다.')
        return 1
    print('저장소 변수 FC_AGENT_ACTORS 가 공유 자료와 같다.')
    return 0


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit('usage: ios_agent_actors.py "<FC_AGENT_ACTORS value>"')
    sys.exit(main(sys.argv[1]))
