#!/usr/bin/env python3
"""Hande sealed chat → Google Drive, two-year rolling window (#1094 작업 분해 4번).

Runs where rclone and the owner's Drive remote live (dungae, like ``filebox-gdrive-sync``, Wiki 서서
RUNBOOK ND-4334). The archive bot writes one HPKE-sealed line per message to
``<archive-dir>/chat/<room>/<YYYY-MM-DD>.jsonl`` (``archive/native-mls/bot/ARCHIVE.md``); the lines
cannot be read without the owner's secret key, which is on neither host. Each run:

1. ``rclone copy <source> <dest>`` — adds and updates only, never deletes. ``<source>`` is an rclone
   path; from dungae the archive host is read over sftp, e.g. ``--source :sftp:/var/lib/hande-archive/chat``
   with ``--rclone-arg=--sftp-ssh=ssh seoseo`` (no temp copy, like the file box sync). Today's (KST)
   day files are left out (``--exclude <today>.jsonl``, #1126): the archive bot appends to them as
   messages arrive, and a file that grows while rclone uploads it fails the run. A day file goes up
   complete the morning after its day; ``--include-today`` restores the old behaviour.
2. ``rclone check --one-way --size-only <source> <dest>`` — everything at the source (today's files
   left out the same way) is in Drive.
3. Only when 1 and 2 both passed: ``rclone delete --min-age <keep-days>d <dest>`` then
   ``rclone rmdirs --leave-root <dest>`` — owner decision 2026-12-16: keep two years (730 days).
   ``--min-age`` reads the Drive modification time, which ``rclone copy`` carries over from the
   source (a day file's last append).

Guards: ``--dest`` must name a folder inside a remote (``remote:folder/…``), never a remote root;
``--keep-days`` is at least 30, so a typo cannot empty the folder. ``--history FILE`` gets one tsv
line per run. A failed run writes one push-spool ``health-alert`` record (code
``archive_drive_failed``, tier ``notice``, deduplicated per KST day) when ``--spool`` is given.

Exit: 0 ok · 1 a step failed (or the alert could not be written) · 2 usage.
"""

import argparse
import datetime
import json
import os
import re
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from push_spool import write_spool_record  # noqa: E402

DEFAULT_KEEP_DAYS = 730
MIN_KEEP_DAYS = 30
KST = datetime.timezone(datetime.timedelta(hours=9))
DEST_RE = re.compile(r'^[A-Za-z0-9_-]+:(?!/*$)[^\n]+$')
NODE_RE = re.compile(r'^[A-Za-z0-9_-]{1,64}$')
STEP_TIMEOUT = {'copy': 3 * 3600, 'check': 3600, 'delete': 1800, 'rmdirs': 1800}
CODE = 'archive_drive_failed'


def plan(args, today=None):
    """The rclone commands of one run, in order: (step, argv).

    ``today`` is the run's KST day (``YYYY-MM-DD``). Unless ``--include-today`` is given, its day
    files are left out of copy and check (#1126): the archive bot appends to them while rclone
    reads, and a file that grows during the upload fails the run. They go up complete the next run.
    """
    rclone = [args.rclone]
    extra = list(args.rclone_arg)
    skip = [] if args.include_today or not today else ['--exclude', '%s.jsonl' % today]
    return [
        ('copy', rclone + ['copy', args.source, args.dest] + skip + extra),
        ('check', rclone + ['check', '--one-way', '--size-only', args.source, args.dest] + skip + extra),
        ('delete', rclone + ['delete', '--min-age', '%dd' % args.keep_days, args.dest] + extra),
        ('rmdirs', rclone + ['rmdirs', '--leave-root', args.dest] + extra),
    ]


def default_runner(argv, timeout):
    try:
        return subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL, timeout=timeout, check=False).returncode
    except subprocess.TimeoutExpired:
        return 124
    except OSError:
        return 127


def run(args, runner, today=None):
    """Runs the plan; deletion only after copy and check passed. Returns {step: rc or None}."""
    results = {}
    for step, argv in plan(args, today):
        if step in ('delete', 'rmdirs') and (results.get('copy') != 0 or results.get('check') != 0):
            results[step] = None
            continue
        results[step] = runner(argv, STEP_TIMEOUT[step])
    return results


def failed_steps(results):
    return [step for step, rc in results.items() if rc not in (0, None)] + (
        ['skipped-delete'] if results.get('delete') is None else [])


def history_line(start, end, results):
    rc = lambda step: '-' if results.get(step) is None else str(results[step])  # noqa: E731
    return '%s\t%s\tcopy_rc=%s\tcheck_rc=%s\tdelete_rc=%s\trmdirs_rc=%s\n' % (
        start.isoformat(timespec='seconds'), end.isoformat(timespec='seconds'),
        rc('copy'), rc('check'), rc('delete'), rc('rmdirs'))


def append_history(path, line):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND | os.O_NOFOLLOW, 0o600)
    try:
        os.write(fd, line.encode('utf-8'))
    finally:
        os.close(fd)


def alert_record(node, results, now):
    """One owner line: which steps failed, never paths or remote names."""
    steps = ', '.join('%s rc=%s' % (s, results[s]) for s in ('copy', 'check', 'delete', 'rmdirs')
                      if results.get(s) not in (0, None))
    text = ('hande archive drive [%s]: Drive 동기화 실패 — %s. 2년 정리는 건너뜀'
            % (node, steps or 'unknown')) if results.get('delete') is None else (
        'hande archive drive [%s]: Drive 2년 정리 실패 — %s (복사·대조는 통과)' % (node, steps))
    day = now.astimezone(KST).strftime('%Y%m%d')
    return {'version': 1, 'event': 'health-alert', 'code': CODE, 'kind': 'transition', 'node': node,
            'recipient': 'owner', 'ts': now.astimezone(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
            'status': 'failed', 'tier': 'notice', 'text': text[:400],
            'dedup': 'hande-archive-drive:%s:%s' % (CODE, day)}


def parse_args(argv):
    p = argparse.ArgumentParser(description='Copy sealed Hande chat to Drive and keep two years (#1094).')
    p.add_argument('--source', required=True, help='rclone path of <archive-dir>/chat')
    p.add_argument('--dest', required=True, help='rclone folder in Drive, e.g. gdrive-own:일/한데기록')
    p.add_argument('--keep-days', type=int, default=DEFAULT_KEEP_DAYS)
    p.add_argument('--rclone', default='rclone')
    p.add_argument('--rclone-arg', action='append', default=[], help='extra flag for every rclone call (repeat)')
    p.add_argument('--history', help='append one tsv line per run here')
    p.add_argument('--spool', help='push spool directory for the failure alert')
    p.add_argument('--node', default='dungae')
    p.add_argument('--include-today', action='store_true',
                   help="also copy and check today's (KST) day files, which may still grow during the run (#1126)")
    args = p.parse_args(argv)
    if not DEST_RE.match(args.dest) or '..' in args.dest.split(':', 1)[1].split('/'):
        p.error('--dest must be a folder inside a remote (remote:folder), never a remote root')
    if args.keep_days < MIN_KEEP_DAYS:
        p.error('--keep-days must be at least %d' % MIN_KEEP_DAYS)
    if not NODE_RE.match(args.node):
        p.error('--node must be an identifier')
    if not args.source or args.source == args.dest:
        p.error('--source must be set and differ from --dest')
    return args


def main(argv=None, runner=default_runner, clock=lambda: datetime.datetime.now(KST)):
    args = parse_args(sys.argv[1:] if argv is None else argv)
    start = clock()
    results = run(args, runner, start.astimezone(KST).strftime('%Y-%m-%d'))
    end = clock()
    failed = failed_steps(results) != []
    code = 1 if failed else 0
    if args.history:
        try:
            append_history(args.history, history_line(start, end, results))
        except OSError:
            code = 1
    alerted = None
    if failed and args.spool:
        record = alert_record(args.node, results, end)
        try:
            name = 'health-alert-%s-%d.json' % (CODE, int(end.timestamp() * 1000))
            alerted = write_spool_record(args.spool, name, record)
        except (OSError, ValueError):
            code = 1
    print(json.dumps({'results': results, 'ok': not failed, 'alert': alerted}, ensure_ascii=False, sort_keys=True))
    return code


if __name__ == '__main__':
    sys.exit(main())
