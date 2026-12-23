#!/usr/bin/env python3
"""윈도우 프로그램에 들어간 외부 크레이트와 Rust 표준 라이브러리의 고지를 폴더 하나에 모은다.

    RUSTUP_TOOLCHAIN=1.91.1 python notices.py <폴더>

잠금 파일이 고정한 소스에서 그대로 옮기고, 같은 글은 한 번만 적는다. 고지를 찾지 못한 크레이트가 있으면 실패한다.
"""
import json
import pathlib
import re
import shutil
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
TARGET = 'x86_64-pc-windows-msvc'
NAMES = re.compile(r'(licen[cs]e|copying|copyright|notice|unlicense)', re.I)
# 크레이트 묶음에 글을 넣지 않은 저장소의 고지. 앱의 암호화 코어가 이미 모아 두었다.
UPSTREAM = HERE.parents[1] / 'experiments' / 'openmls-browser' / 'THIRD-PARTY-NOTICES.txt'


def run(*command):
    return subprocess.run(command, cwd=HERE, check=True, stdout=subprocess.PIPE).stdout.decode('utf-8')


def linked():
    """프로그램에 들어가는 외부 크레이트. 시험과 빌드에만 쓰는 것은 뺀다."""
    tree = run('cargo', 'tree', '--locked', '--target', TARGET, '-e', 'normal,no-proc-macro', '--prefix', 'none', '-f', '{p}')
    used = set(re.findall(r'^(\S+) v(\S+)', tree, re.M))
    packages = json.loads(run('cargo', 'metadata', '--format-version', '1', '--locked', '--filter-platform', TARGET))['packages']
    return sorted((p for p in packages if p['source'] and (p['name'], p['version']) in used), key=lambda p: (p['name'], p['version']))


def tidy(text):
    return '\n'.join(line.rstrip() for line in text.splitlines()).strip()


def upstream():
    parts, found = re.split(r'^## (.+)$', UPSTREAM.read_text('utf-8'), flags=re.M), {}
    for title, text in zip(parts[1::2], parts[2::2]):
        if match := re.match(r'Upstream workspace notice: [^/]+/(\S+) / \S+ / (\S+)$', title):
            found.setdefault(match[1], {}).setdefault(match[2], tidy(text))
    return found


def main(out):
    crates, kept, texts, missing = linked(), upstream(), {}, []
    for crate in crates:
        name = f"{crate['name']} {crate['version']}"
        folder = pathlib.Path(crate['manifest_path']).parent
        own = {path.name: tidy(path.read_text('utf-8', 'replace')) for path in sorted(folder.iterdir()) if path.is_file() and NAMES.match(path.name)}
        home = re.search(r'github\.com/[^/]+/([^/#]+)', crate['repository'] or '')
        if not own and crate['license'] != 'MPL-2.0':  # MPL-2.0 의 글은 머리말의 주소로 갈음한다
            own = kept.get(home and home[1], {})
            if not own:
                missing.append(name)
        for file, text in own.items():
            texts.setdefault(text, []).append(f'{name} / {file}')
    if missing:
        sys.exit('고지를 찾지 못한 크레이트: ' + ', '.join(missing))
    lines = [
        '한데 PC 프로그램(hande-pc.exe)에 들어간 외부 소프트웨어의 고지',
        '',
        '아래 크레이트는 고치지 않은 원본이고, 소스는 https://crates.io/crates/<이름>/<판> 에서 받을 수 있습니다.',
        '앱과 함께 쓰는 암호화 코어의 저장 부분은 openmls_memory_storage 0.6.0(MIT)을 고쳐 쓴 것입니다.',
        'MPL-2.0 의 글은 https://mozilla.org/MPL/2.0/ 에, Rust 표준 라이브러리의 고지는 옆의 RUST-STDLIB-NOTICES.html 에 있습니다.',
        '',
        *(f"- {c['name']} {c['version']} — {c['license']} — {c['repository']}" for c in crates),
    ]
    for text, users in texts.items():
        lines += ['', '=' * 78, *users, '=' * 78, '', text]
    out.mkdir(parents=True, exist_ok=True)
    (out / 'THIRD-PARTY-NOTICES.txt').write_text('\n'.join(lines) + '\n', 'utf-8')
    library = pathlib.Path(run('rustc', '--print', 'sysroot').strip()) / 'share' / 'doc' / 'rust' / 'COPYRIGHT-library.html'
    shutil.copyfile(library, out / 'RUST-STDLIB-NOTICES.html')
    sys.stdout.reconfigure(encoding='utf-8')
    print(f'크레이트 {len(crates)}개, 고지 {len(texts)}가지')


if __name__ == '__main__':
    main(pathlib.Path(sys.argv[1]).resolve())
