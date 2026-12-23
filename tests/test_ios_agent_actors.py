"""iPhone 에이전트 목록(FC_AGENT_ACTORS)이 코드의 세 곳에서 공유 자료와 같은지 본다(#1047 B-6)."""
import contextlib
import io
import json
from pathlib import Path
import re
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT/'scripts'))
import ios_agent_actors

PROJECT = ROOT/'archive/native-mls/ios/project.yml'
RELEASE = ROOT/'.github/workflows/native-mls-ios-release.yml'
SHARED = json.loads(ios_agent_actors.SHARED.read_text(encoding='utf-8'))['agent_actors']


class IosAgentActorsTests(unittest.TestCase):
    def test_lists_in_code_match_the_shared_data(self):
        project = re.findall(r'^ +FC_AGENT_ACTORS: *(.*)$', PROJECT.read_text(encoding='utf-8'), re.M)
        release = re.findall(r"vars\.FC_AGENT_ACTORS \|\| '(.*?)'", RELEASE.read_text(encoding='utf-8'))
        self.assertEqual((len(project), len(release)), (2, 1), '목록을 적은 곳의 수가 바뀌었다 — 이 시험도 맞춘다')
        places = ('project.yml 앱', 'project.yml 알림 확장', '배포 워크플로 기본값')
        for place, value in zip(places, project + release):
            with self.subTest(place):
                self.assertEqual(ios_agent_actors.difference(value), '')

    def test_difference_follows_the_app(self):
        self.assertEqual(ios_agent_actors.difference(' , '.join(reversed(SHARED)) + ',,'), '')
        self.assertEqual(ios_agent_actors.difference(','.join(SHARED[1:] + ['newbot'])),
                         f"빠짐 ['{SHARED[0]}'] / 더 있음 ['newbot']")
        # 앱은 줄바꿈을 지우지 않아 마지막 에이전트를 놓친다.
        self.assertIn(f"빠짐 ['{SHARED[-1]}']", ios_agent_actors.difference(','.join(SHARED) + '\n'))

    def test_release_check_stops_only_on_a_different_value(self):
        for value, code in ((','.join(SHARED), 0), ('', 0), (' ', 1), (','.join(SHARED[:-1]), 1)):
            with self.subTest(value), contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(ios_agent_actors.main(value), code)
            self.assertEqual(out.getvalue().startswith('::error::'), code == 1)


if __name__ == '__main__':
    unittest.main()
