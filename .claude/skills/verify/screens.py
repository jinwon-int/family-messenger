#!/usr/bin/env python3
"""Open the hande web app as two people, run the steps of --try, and save screenshots.

Standard screens: a two-person room on a PC and on a phone width, in the night and day themes.
--try FILE.py defines run(owner, mom, shot): Playwright pages with the room open, and
shot(page, name) to save another PNG. Use it to drive the exact thing you changed.

Exits 1 when a page throws or the steps fail. Loopback and synthetic data only.
"""
import argparse
import importlib.util
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from playwright.sync_api import sync_playwright

REPO = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO / 'archive' / 'native-mls' / 'tests'))
from native_hande_web_smoke import HANDE, HOST, ROOM, Relay, free_port  # noqa: E402

PC, PHONE = {'width': 1280, 'height': 900}, {'width': 390, 'height': 844}
LONG = ('## 저녁 준비 결과\n\n장보기는 끝났고, **밥은 7시**에 먹습니다.\n\n| 할 일 | 담당 |\n|---|---|\n'
        '| 국 끓이기 | 엄마 |\n| 상 차리기 | 아빠 |\n\n- 후식은 사과\n- `우유`는 내일 사기')


def t(name):
    return f'[data-testid="{name}"]'


def open_as(browser, base, actor, errors):
    page = browser.new_context(viewport=PC).new_page()
    page.on('pageerror', lambda e: errors.append(f'{actor}: {e}'))
    page.goto(base + '/')
    page.fill(t('actor-input'), actor)
    page.click(t('actor-submit'))
    page.wait_for_selector(t('room-list'))
    return page


def joined(page, members):
    page.wait_for_function('([s, n]) => Number(document.querySelector(s)?.dataset.members || 0) >= n',
                           arg=[t('room-item'), members])


def send(page, other, text, expect):
    page.fill(t('composer'), text)
    page.press(t('composer'), 'Enter')
    for p in (page, other):
        p.locator(t('bubble'), has_text=expect).first.wait_for()


def make_room(owner, mom):
    for page, menu, field, submit in ((owner, 'menu-create', 'create-room', 'create-submit'),
                                      (mom, 'menu-join', 'join-room', 'join-submit')):
        page.click(t('open-menu'))
        page.click(t(menu))
        page.fill(t(field), ROOM)
        page.click(t(submit))
        if page is owner:
            joined(owner, 1)
    mom.locator(t('status'), has_text='참여를 요청했습니다').wait_for()
    owner.click(t('room-item'))
    owner.click(t('open-invite'))
    owner.fill(t('invite-device'), mom.text_content(t('device-label')).strip())
    owner.click(t('invite-submit'))
    joined(owner, 2)
    joined(mom, 2)
    mom.click(t('room-item'))
    send(owner, mom, '오늘 저녁 몇 시에 먹어요?', '몇 시에')
    send(mom, owner, '7시쯤 어때요 🍚', '7시쯤')
    send(owner, mom, LONG, '저녁 준비 결과')


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--bundle', required=True, type=Path)
    ap.add_argument('--relay-binary', required=True, type=Path)
    ap.add_argument('--out', required=True, type=Path)
    ap.add_argument('--try', dest='steps', type=Path)
    args = ap.parse_args()
    steps = None
    if args.steps:
        spec = importlib.util.spec_from_file_location('steps', args.steps)
        steps = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(steps)

    args.out.mkdir(parents=True, exist_ok=True)
    for old in args.out.glob('*.png'):
        old.unlink()
    errors, saved = [], []

    def shot(page, name):
        path = args.out / f'{name}.png'
        page.screenshot(path=str(path), animations='disabled')
        saved.append(path)

    work = Path(tempfile.mkdtemp(prefix='hande-verify-'))
    web, data = work / 'hande', work / 'data'
    data.mkdir(mode=0o700)
    subprocess.run([str(HANDE / 'build.sh'), str(args.bundle), str(web)], check=True, stdout=subprocess.DEVNULL)
    relay = Relay(args.relay_binary, free_port(), data, web, work / 'relay.log')
    failure = None
    try:
        relay.start()
        with sync_playwright() as p:
            browser = p.chromium.launch()
            base = f'http://{HOST}:{relay.port}'
            owner = mom = None
            try:
                owner, mom = (open_as(browser, base, actor, errors) for actor in ('owner', 'mom'))
                make_room(owner, mom)
                for theme in ('night', 'day'):
                    owner.evaluate("v => localStorage.setItem('hande:theme', v)", theme)
                    owner.set_viewport_size(PC)
                    owner.reload()
                    owner.locator(t('bubble'), has_text='저녁 준비 결과').first.wait_for()
                    shot(owner, f'pc-{theme}')
                    owner.set_viewport_size(PHONE)
                    shot(owner, f'phone-{theme}')
                owner.set_viewport_size(PC)
                if steps:
                    steps.run(owner, mom, shot)
            except Exception as e:  # noqa: BLE001 — reported below, after the pictures of the failure
                failure = e
                for name, page in (('owner', owner), ('mom', mom)):
                    if page:
                        shot(page, f'failed-{name}')
            browser.close()
    finally:
        relay.stop()
        shutil.rmtree(work, ignore_errors=True)
    print('\n'.join(['screens (open and look at each one):', *map(str, saved)]))
    for line in errors:
        print('page error — ' + line)
    if failure:
        print(f'steps FAILED — {type(failure).__name__}: {failure}')
    return 1 if failure or errors else 0


if __name__ == '__main__':
    sys.exit(main())
