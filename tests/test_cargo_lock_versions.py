"""웹 · 봇 · host-core · 앱의 Cargo.lock이 같은 라이브러리를 새로 다른 버전으로 적지 않는지 본다(#1047 B-4)."""
from pathlib import Path
import tomllib
import unittest

ROOT = Path(__file__).resolve().parents[1]
# 이미 버전이 섞여 있는 것(2026-12-25). 버전을 맞췄으면 그 줄을 지운다.
KNOWN = {
    'aead': '0.5.2 0.6.1',
    'aes': '0.8.4 0.9.4',
    'aes-gcm': '0.10.3 0.11.1',
    'bitflags': '2.13.1 2.13.2',
    'block-buffer': '0.10.4 0.12.1',
    'cc': '1.4.5 1.5.1 1.6.0',
    'cfg-if': '1.0.4 1.0.5',
    'cipher': '0.4.4 0.5.3',
    'cpufeatures': '0.2.17 0.3.1',
    'crypto-common': '0.1.7 0.2.2',
    'ctr': '0.9.2 0.10.1',
    'digest': '0.10.7 0.11.3',
    'find-msvc-tools': '0.1.12 0.1.14',
    'getrandom': '0.2.17 0.4.3',
    'ghash': '0.5.1 0.6.0',
    'hybrid-array': '0.4.14 0.4.15',
    'inout': '0.1.4 0.2.6',
    'libc': '0.2.189 0.2.190',
    'polyval': '0.6.2 0.7.3',
    'rand': '0.10.2 0.10.3',
    'sha2': '0.10.9 0.11.0',
    'syn': '2.0.119 3.0.5 3.0.6',
    'thiserror': '2.0.20 2.0.21',
    'thiserror-impl': '2.0.20 2.0.21',
    'unicode-ident': '1.0.24 1.0.26',
    'universal-hash': '0.5.1 0.6.1',
    'uuid': '1.26.0 1.26.1 1.27.0',
    'windows-link': '0.2.1 0.101.0',
    'zerocopy': '0.8.56 0.8.59',
    'zerocopy-derive': '0.8.56 0.8.59',
}


def new_differences(locks, known):
    """{폴더: Cargo.lock 글}에서 폴더마다 버전이 다르고 known에 없는 버전이 든 라이브러리를 한 줄씩 적는다."""
    libraries = {}
    for folder, text in sorted(locks.items()):
        for package in tomllib.loads(text)['package']:
            libraries.setdefault(package['name'], {}).setdefault(folder, []).append(package['version'])
    return [f'{name}: ' + ' · '.join(f"{folder} {' '.join(found)}" for folder, found in used.items())
            for name, used in sorted(libraries.items())
            if len(set(map(tuple, used.values()))) > 1
            and not set(sum(used.values(), [])) <= set(known.get(name, '').split())]


class CargoLockVersionsTests(unittest.TestCase):
    def test_no_new_difference(self):
        locks = {path.parent.name: path.read_text(encoding='utf-8') for path in ROOT.glob('archive/*/*/Cargo.lock')}
        self.assertLessEqual({'openmls-browser', 'bot', 'host-core', 'ios-ffi'}, set(locks), 'Cargo.lock이 없다')
        if new := new_differences(locks, KNOWN):
            self.fail('\n'.join([
                '라이브러리 버전이 새로 어긋났다. 어긋난 폴더에서 `cargo update <이름> --precise <버전>`으로 맞춘다.',
                '맞출 수 없으면 이 시험의 KNOWN에 그 라이브러리의 버전을 모두 적는다.', *new]))

    def test_reports_only_versions_that_are_not_known(self):
        def lock(*packages):
            return ''.join('[[package]]\nname = "{}"\nversion = "{}"\n'.format(*item.split()) for item in packages)
        locks = {'app': lock('alone 1.0', 'copy 1.0', 'copy 2.0', 'known 1.1', 'moved 1.2', 'same 1.0'),
                 'bot': lock('copy 1.0', 'known 1.0', 'moved 1.0', 'same 1.0')}
        self.assertEqual(new_differences(locks, {'known': '1.0 1.1', 'moved': '1.0 1.1'}),
                         ['copy: app 1.0 2.0 · bot 1.0', 'moved: app 1.2 · bot 1.0'])


if __name__ == '__main__':
    unittest.main()
