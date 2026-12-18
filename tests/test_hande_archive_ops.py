"""#1094 작업 분해 4·6번 — 한데 기록 운영 스크립트의 단위 검사(rclone·systemd·journal 은 주입, 네트워크 없음).

- scripts/hande_archive_place.py: 기록 첨부 → 파일보관함 배치(추가만·덮어쓰기 없음), 로컬 봉인 대화 정리
- scripts/hande_archive_drive.py: 봉인 대화 → Drive 복사·대조 뒤에만 730일 정리
- scripts/hande_archive_watch.py: 기록 봇 멈춤·지연 감시
"""
import contextlib
import datetime
import io
import json
import os
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parents[1] / 'scripts'))
import hande_archive_drive as drive  # noqa: E402
import hande_archive_place as place  # noqa: E402
import hande_archive_watch as watch  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
NOW = 1_800_000_000.0
TODAY = datetime.date(2027, 1, 15)


def quiet(fn, *args, **kwargs):
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        code = fn(*args, **kwargs)
    return code, json.loads(out.getvalue().strip().splitlines()[-1])


class PlaceTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        base = Path(self.tmp.name)
        self.archive = base / 'archive'
        self.filebox = base / 'uploaded_files'
        (self.archive / 'files').mkdir(parents=True)
        self.filebox.mkdir()

    def tearDown(self):
        self.tmp.cleanup()

    def put(self, room, month, name, data):
        d = self.archive / 'files' / room / month
        d.mkdir(parents=True, exist_ok=True)
        (d / name).write_bytes(data)
        return d / name

    def place(self, *extra):
        return quiet(place.main, ['--archive-dir', str(self.archive), '--filebox', str(self.filebox), *extra],
                     today_fn=lambda: TODAY)

    def test_copies_once_with_mode_and_keeps_the_source(self):
        src = self.put('family', '2026-12', '20261216-142058_owner_9_가족_사진_1.jpg', b'\xff\xd8 jpeg')
        code, summary = self.place()
        self.assertEqual((code, summary['copied'], summary['present']), (0, 1, 0))
        dest = self.filebox / '한데' / 'family' / '2026-12' / src.name
        self.assertEqual(dest.read_bytes(), b'\xff\xd8 jpeg')
        self.assertEqual(dest.stat().st_mode & 0o777, 0o644)
        self.assertEqual((self.filebox / '한데' / 'family').stat().st_mode & 0o777, 0o755)
        self.assertTrue(src.exists(), 'the archive copy stays')
        self.assertEqual([p.name for p in dest.parent.iterdir()], [src.name], 'no part file left')
        code, summary = self.place()
        self.assertEqual((code, summary['copied'], summary['present']), (0, 0, 1), 'idempotent')

    def test_a_different_file_at_the_name_is_a_conflict_and_is_kept(self):
        src = self.put('family', '2026-12', 'a.jpg', b'archive bytes')
        dest_dir = self.filebox / '한데' / 'family' / '2026-12'
        dest_dir.mkdir(parents=True)
        (dest_dir / 'a.jpg').write_bytes(b'someone else')
        code, summary = self.place()
        self.assertEqual((code, summary['conflict_count']), (1, 1))
        self.assertEqual(summary['conflicts'], ['한데/family/2026-12/a.jpg'])
        self.assertEqual((dest_dir / 'a.jpg').read_bytes(), b'someone else', 'never overwritten')
        self.assertTrue(src.exists())

    def test_only_names_the_bot_writes_are_taken(self):
        self.put('family', '2026-12', '.x.jpg.part', b'in progress')
        self.put('family', 'not-a-month', 'b.jpg', b'x')
        self.put('bad room', '2026-12', 'c.jpg', b'x')
        real = self.put('family', '2026-12', 'ok.png', b'png')
        os.symlink(real, self.archive / 'files' / 'family' / '2026-12' / 'link.png')
        code, summary = self.place()
        self.assertEqual((code, summary['copied']), (0, 1))
        placed = self.filebox / '한데' / 'family' / '2026-12'
        self.assertEqual(sorted(p.name for p in placed.iterdir()), ['ok.png'])

    def test_a_symlinked_destination_folder_is_refused(self):
        self.put('family', '2026-12', 'a.jpg', b'x')
        elsewhere = Path(self.tmp.name) / 'elsewhere'
        elsewhere.mkdir()
        (self.filebox / '한데').mkdir()
        os.symlink(elsewhere, self.filebox / '한데' / 'family')
        code, summary = self.place()
        self.assertEqual((code, summary['failed']), (1, 1))
        self.assertEqual(list(elsewhere.iterdir()), [])

    def test_publish_never_replaces_a_name_with_or_without_hard_links(self):
        from unittest import mock
        d = Path(self.tmp.name)
        modes = [('rename', mock.patch.object(place.os, 'link', None, create=True))]
        if hasattr(os, 'link'):
            modes.append(('link', contextlib.nullcontext()))
        for label, patch in modes:
            with self.subTest(label), patch:
                part, dest = d / ('.%s.part' % label), d / label
                part.write_bytes(b'new')
                self.assertTrue(place.publish(part, dest))
                self.assertEqual((dest.read_bytes(), part.exists()), (b'new', False))
                part.write_bytes(b'newer')
                self.assertFalse(place.publish(part, dest))
                self.assertEqual((dest.read_bytes(), part.exists()), (b'new', False))

    def test_dry_run_writes_nothing(self):
        self.put('family', '2026-12', 'a.jpg', b'x')
        code, summary = self.place('--dry-run')
        self.assertEqual((code, summary['copied'], summary['dry_run']), (0, 1, True))
        self.assertFalse((self.filebox / '한데').exists())

    def test_chat_prune_by_the_day_in_the_name_and_never_below_two_years(self):
        chat = self.archive / 'chat' / 'family'
        chat.mkdir(parents=True)
        # 2027-01-15 기준: 2025-01-15 는 정확히 730일 전이라 남고, 2025-01-14(731일)부터 지운다.
        for day in ('2024-12-31', '2025-01-14', '2025-01-15', '2026-12-16'):
            (chat / ('%s.jsonl' % day)).write_text('{}\n')
        (chat / 'notes.txt').write_text('kept')
        code, summary = self.place('--chat-keep-days', '730')
        self.assertEqual((code, summary['pruned_chat']), (0, 2))
        self.assertEqual(sorted(p.name for p in chat.iterdir()), ['2025-01-15.jsonl', '2026-12-16.jsonl', 'notes.txt'])
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            place.parse_args(['--archive-dir', str(self.archive), '--filebox', str(self.filebox),
                              '--chat-keep-days', '30'])

    def test_paths_must_be_absolute_plain_dirs(self):
        with contextlib.redirect_stderr(io.StringIO()):
            for bad in (['--archive-dir', 'relative', '--filebox', str(self.filebox)],
                        ['--archive-dir', str(self.archive), '--filebox', str(self.filebox), '--subdir', '../x']):
                with self.assertRaises(SystemExit):
                    place.parse_args(bad)


class FakeRclone:
    def __init__(self, codes=None):
        self.codes = codes or {}
        self.calls = []

    def __call__(self, argv, timeout):
        self.calls.append(argv)
        return self.codes.get(argv[1], 0)


class DriveTest(unittest.TestCase):
    BASE = ['--source', ':sftp:/var/lib/hande-archive/chat', '--dest', 'gdrive-own:일/한데기록',
            '--rclone-arg=--sftp-ssh=ssh seoseo']

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.spool = Path(self.tmp.name) / 'spool'
        self.spool.mkdir()
        self.history = Path(self.tmp.name) / 'history.tsv'

    def tearDown(self):
        self.tmp.cleanup()

    def drive(self, fake, *extra):
        clock = lambda: datetime.datetime(2026, 12, 17, 5, 47, tzinfo=drive.KST)  # noqa: E731
        return quiet(drive.main, [*self.BASE, '--history', str(self.history), '--spool', str(self.spool), *extra],
                     runner=fake, clock=clock)

    def test_copy_check_then_two_year_delete(self):
        fake = FakeRclone()
        code, summary = self.drive(fake)
        self.assertEqual((code, summary['ok'], summary['alert']), (0, True, None))
        self.assertEqual([c[1] for c in fake.calls], ['copy', 'check', 'delete', 'rmdirs'])
        self.assertEqual(fake.calls[2][2:5], ['--min-age', '730d', 'gdrive-own:일/한데기록'])
        self.assertIn('--one-way', fake.calls[1])
        self.assertTrue(all(c[-1] == '--sftp-ssh=ssh seoseo' for c in fake.calls))
        # #1126: today's growing day files stay out of copy and check, not out of the 2-year delete.
        for call in fake.calls[:2]:
            self.assertEqual(call[-3:-1], ['--exclude', '2026-12-17.jsonl'])
        self.assertTrue(all('--exclude' not in c for c in fake.calls[2:]))
        self.assertIn('copy_rc=0\tcheck_rc=0\tdelete_rc=0\trmdirs_rc=0', self.history.read_text())
        self.assertEqual(list(self.spool.iterdir()), [])

    def test_no_delete_after_a_failed_copy_or_check(self):
        for failing in ('copy', 'check'):
            fake = FakeRclone({failing: 3})
            code, summary = self.drive(fake)
            self.assertEqual(code, 1)
            self.assertNotIn('delete', [c[1] for c in fake.calls], failing)
            self.assertIsNone(summary['results']['delete'])
        records = [json.loads(p.read_text()) for p in self.spool.iterdir()]
        self.assertTrue(records)
        self.assertEqual({r['code'] for r in records}, {'archive_drive_failed'})
        self.assertEqual({r['tier'] for r in records}, {'notice'})
        self.assertIn('2년 정리는 건너뜀', records[0]['text'])
        self.assertNotIn('gdrive-own', records[0]['text'], 'no remote names in the owner line')
        self.assertEqual(records[0]['dedup'], 'hande-archive-drive:archive_drive_failed:20261217')

    def test_today_is_the_kst_day_of_the_run_start(self):
        # 21:00 UTC on 12-17 is 06:00 KST on 12-18: the KST day decides which files still grow.
        fake = FakeRclone()
        clock = lambda: datetime.datetime(2026, 12, 17, 21, 0, tzinfo=datetime.timezone.utc)  # noqa: E731
        quiet(drive.main, [*self.BASE], runner=fake, clock=clock)
        self.assertEqual(fake.calls[0][-3:-1], ['--exclude', '2026-12-18.jsonl'])

    def test_include_today_keeps_the_old_behaviour(self):
        fake = FakeRclone()
        code, _ = self.drive(fake, '--include-today')
        self.assertEqual(code, 0)
        self.assertTrue(all('--exclude' not in c for c in fake.calls))

    def test_a_failed_delete_is_reported(self):
        code, summary = self.drive(FakeRclone({'delete': 1}))
        self.assertEqual((code, summary['ok']), (1, False))

    def test_guards_refuse_a_remote_root_and_a_short_window(self):
        with contextlib.redirect_stderr(io.StringIO()):
            for dest in ('gdrive-own:', 'gdrive-own:/', 'not-a-remote', 'gdrive-own:일/../x'):
                with self.assertRaises(SystemExit, msg=dest):
                    drive.parse_args(['--source', 'x:/a', '--dest', dest])
            with self.assertRaises(SystemExit):
                drive.parse_args(['--source', 'x:/a', '--dest', 'gdrive-own:일/한데기록', '--keep-days', '7'])


class WatchArgs:
    lag_minutes = 120
    stale_minutes = 10


def health(updated=NOW - 30, rooms=(), relay=None):
    return {'version': 1, 'device': 'archive-seoseo', 'updated': updated,
            'relay': relay or {'state': 'up', 'since': NOW - 3600}, 'rooms': list(rooms)}


class WatchClassifyTest(unittest.TestCase):
    up_unit = {'active': True, 'restarts': 4}

    def test_up(self):
        self.assertEqual(watch.classify(NOW, 4, self.up_unit, 0, health(), {}, WatchArgs), (watch.UP, []))

    def test_down_reasons(self):
        cases = [
            ({'active': False, 'restarts': 4, 'detail': 'ActiveState=failed'}, 4, 0, health(), 'service not active'),
            ({'active': True, 'restarts': 6}, 4, 0, health(), 'restarted 2 time(s)'),
            (self.up_unit, 4, 3, health(), 'archive_failed x3'),
            (self.up_unit, 4, 0, None, 'health.json missing'),
            (self.up_unit, 4, 0, health(updated=NOW - 3600), 'health.json stale'),
            (self.up_unit, 4, 0, health(rooms=[{'room': 'family', 'mode': 'archive', 'halted': True,
                                                'halt_reason': 'history_gap'}]), 'room family halted (history_gap)'),
        ]
        for unit, prev, failures, h, reason in cases:
            state, reasons = watch.classify(NOW, prev, unit, failures, h, {}, WatchArgs)
            self.assertEqual(state, watch.DOWN, reason)
            self.assertTrue(any(r.startswith(reason) for r in reasons), (reason, reasons))

    def test_a_halted_room_in_another_mode_is_not_ours(self):
        h = health(rooms=[{'room': 'x', 'mode': 'agent', 'halted': True}])
        self.assertEqual(watch.classify(NOW, 4, self.up_unit, 0, h, {}, WatchArgs)[0], watch.UP)

    def test_lag(self):
        lag = {'family': 3 * 3600, 'daegyo': 60}
        state, reasons = watch.classify(NOW, 4, self.up_unit, 0, health(), lag, WatchArgs)
        self.assertEqual((state, reasons), (watch.LAG, ['room family oldest unarchived 3.0h']))
        unreachable = health(relay={'state': 'unreachable', 'since': NOW - 4 * 3600})
        self.assertEqual(watch.classify(NOW, 4, self.up_unit, 0, unreachable, {}, WatchArgs)[0], watch.LAG)


class RelayLagTest(unittest.TestCase):
    def test_oldest_application_event_past_the_cursor_or_join(self):
        with tempfile.TemporaryDirectory() as tmp:
            db = Path(tmp) / 'relay.db'
            conn = sqlite3.connect(db)
            conn.executescript("""
                CREATE TABLE mls_rooms (room TEXT, closed_at INTEGER);
                CREATE TABLE mls_members (room TEXT, device TEXT, actor TEXT, added_seq INTEGER);
                CREATE TABLE mls_cursors (room TEXT, device TEXT, seq INTEGER, removed_at INTEGER, removed_seq INTEGER);
                CREATE TABLE mls_events (room TEXT, seq INTEGER, device TEXT, kind TEXT, created_at INTEGER);
                INSERT INTO mls_rooms VALUES ('family', NULL), ('agents', NULL), ('old', 5);
                INSERT INTO mls_members VALUES ('family','arch','archive',10), ('agents','arch','archive',100),
                                               ('old','arch','archive',1), ('other','arch','archive',1);
                INSERT INTO mls_cursors VALUES ('family','arch',20,NULL,NULL);
                -- family: seq 15 is acked (<= cursor 20); 21 waits; the commit and the bot's own do not count
                INSERT INTO mls_events VALUES ('family',15,'owner-pc','application',1000),
                                              ('family',21,'owner-pc','application',2000),
                                              ('family',22,'owner-pc','commit',1500),
                                              ('family',23,'arch','application',1200),
                                              ('agents',99,'owner-pc','application',500),
                                              ('agents',101,'owner-pc','application',3000),
                                              ('old',2,'owner-pc','application',10);
            """)
            conn.commit()
            conn.close()
            self.assertEqual(watch.relay_lag(str(db), 'arch', 5000), {'family': 3000, 'agents': 2000})
            self.assertIsNone(watch.relay_lag(str(Path(tmp) / 'absent.db'), 'arch', 5000))


class WatchRunTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        base = Path(self.tmp.name)
        self.spool = base / 'spool'
        self.spool.mkdir()
        self.health = base / 'health.json'
        self.state = base / 'state' / 'state.json'

    def tearDown(self):
        self.tmp.cleanup()

    def cycle(self, now, unit, failures=0, h=None):
        self.health.write_text(json.dumps(h if h is not None else health(updated=now - 30)))
        argv = ['--health', str(self.health), '--spool', str(self.spool), '--node', 'seoseo',
                '--state', str(self.state)]
        return quiet(watch.main, argv, clock=lambda: now, unit_fn=lambda _: unit,
                     journal_fn=lambda _u, _s: failures, lag_fn=lambda *_: None)

    def records(self):
        return sorted((json.loads(p.read_text()) for p in self.spool.iterdir()), key=lambda r: r['ts'])

    def test_a_crash_loop_alerts_once_after_the_threshold_and_recovers(self):
        restarts = 1
        for i in range(3):
            restarts += 1  # one more restart every run: archive_failed ends the session each time
            code, summary = self.cycle(NOW + i * 300, {'active': True, 'restarts': restarts}, failures=1)
            self.assertEqual(code, 0)
        records = self.records()
        self.assertEqual([r['code'] for r in records], ['archive_down'])
        self.assertEqual(records[0]['tier'], 'notice')
        self.assertIn('archive_failed x1', records[0]['text'])
        for i in range(3, 6):
            self.cycle(NOW + i * 300, {'active': True, 'restarts': restarts})
        self.assertEqual([r['code'] for r in self.records()], ['archive_down', 'archive_recovered'])

    def test_first_up_after_install_is_silent(self):
        for i in range(4):
            self.cycle(NOW + i * 300, {'active': True, 'restarts': 0})
        self.assertEqual(self.records(), [])
        self.assertEqual(json.loads(self.state.read_text())['state'], 'up')


class DeployPackageTest(unittest.TestCase):
    PKG = ROOT / 'deploy' / 'hande-archive'
    SCRIPT_UNITS = ('hande-archive-drive.service', 'hande-archive-place.service', 'hande-archive-watch.service')

    def env_example(self):
        values = {}
        for line in (self.PKG / 'archive.env.example').read_text().splitlines():
            if line and not line.startswith('#'):
                key, _, value = line.partition('=')
                values[key] = value
        return values

    def directives(self, unit):
        """Non-comment ``Key=value`` lines of a unit, continuation lines joined."""
        text = (self.PKG / unit).read_text().replace('\\\n', ' ')
        return [line for line in text.splitlines() if line and not line.startswith('#')]

    def test_every_unit_has_its_timer_or_is_the_long_running_bot(self):
        units = sorted(u.name for u in self.PKG.glob('*.service'))
        self.assertEqual(units, ['hande-archive-bot.service', 'hande-archive-drive.service',
                                 'hande-archive-jwt-refresh.service', 'hande-archive-place.service',
                                 'hande-archive-watch.service'])
        for unit in units:
            if unit != 'hande-archive-bot.service':
                self.assertTrue((self.PKG / unit.replace('.service', '.timer')).is_file(), unit)
            self.assertIn('EnvironmentFile=/etc/hande-archive/archive.env', self.directives(unit), unit)

    def test_script_units_point_at_existing_scripts(self):
        for unit in self.SCRIPT_UNITS:
            text = (self.PKG / unit).read_text()
            script = text.split('/opt/family-messenger/scripts/', 1)[1].split()[0]
            self.assertTrue((ROOT / 'scripts' / script).is_file(), unit)

    def test_env_example_has_no_trailing_comments_and_matches_the_units(self):
        text = (self.PKG / 'archive.env.example').read_text()
        self.assertFalse([line for line in text.splitlines() if not line.startswith('#') and '#' in line])
        env = self.env_example()
        self.assertEqual(env['ARCHIVE_DIR'], '/var/lib/hande-archive')
        self.assertEqual(env['ARCHIVE_ROOMS_DIR'], '/var/lib/hande-archive-bot/rooms')
        self.assertTrue(env['ARCHIVE_DEVICE'].startswith('archive-'), 'actor = first segment = archive')

    def test_bot_unit_is_an_archive_steward_writing_only_its_own_dirs(self):
        lines = self.directives('hande-archive-bot.service')
        exec_start = next(line for line in lines if line.startswith('ExecStart='))
        words = exec_start.split()
        self.assertEqual(words[0], 'ExecStart=/opt/hande-archive-bot/bin/native-mls-bot')
        self.assertEqual(words[1:4], ['${ARCHIVE_RELAY_URL}', 'steward', '${ARCHIVE_DEVICE}'])
        flags = dict(zip(words[4::2], words[5::2]))
        env = self.env_example()
        self.assertEqual(flags['--archive-dir'], env['ARCHIVE_DIR'])
        self.assertEqual(flags['--rooms-dir'], env['ARCHIVE_ROOMS_DIR'], 'the watch reads health.json there')
        self.assertEqual(flags['--archive-recipient-file'], '/etc/hande-archive/recipient')
        self.assertEqual(flags['--access-jwt-file'], '/var/lib/hande-archive-bot/bot/jwt')
        self.assertEqual(flags['--identity-file'], '/var/lib/hande-archive-bot/bot/identity.json')
        for directive in ('User=hande-archive', 'ProtectSystem=strict', 'ProtectHome=true', 'NoNewPrivileges=true',
                          'Restart=on-failure', 'ReadWritePaths=/var/lib/hande-archive-bot /var/lib/hande-archive'):
            self.assertIn(directive, lines)

    def test_jwt_refresh_keeps_the_secret_off_the_command_line(self):
        unit = self.directives('hande-archive-jwt-refresh.service')
        self.assertIn('ExecStart=/opt/hande-archive-bot/bin/hande-archive-jwt-refresh.sh', unit)
        timer = self.directives('hande-archive-jwt-refresh.timer')
        self.assertFalse([line for line in timer if line.startswith('Persistent=')], '#799')
        script = self.PKG / 'hande-archive-jwt-refresh.sh'
        self.assertTrue(os.access(script, os.X_OK))
        self.assertEqual(subprocess.run(['bash', '-n', str(script)], check=False).returncode, 0)
        code = [line for line in script.read_text().splitlines() if not line.lstrip().startswith('#')]
        secret_lines = [line for line in code if 'CF_ACCESS_CLIENT_SECRET' in line]
        self.assertTrue(all(line.startswith((':', 'printf', 'unset')) for line in secret_lines), secret_lines)
        curl = [line for line in code if 'curl ' in line]
        self.assertEqual(len(curl), 1)
        self.assertIn('-H @"$work/h"', curl[0])
        shown = [line for line in code if line.lstrip().startswith('echo')]
        self.assertFalse([line for line in shown if '$jwt' in line or '$cn' in line], 'values are never printed')


if __name__ == '__main__':
    unittest.main()
