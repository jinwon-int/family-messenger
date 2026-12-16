#!/usr/bin/env python3
"""Hande archive placement (#1094 작업 분해 4번, archive host side).

The archive bot (``native-mls-bot`` steward with ``--archive-dir``, see
``archive/native-mls/bot/ARCHIVE.md``) writes each decrypted attachment to
``<archive-dir>/files/<room>/<YYYY-MM>/<name>``. Owner decision D4 (2026-12-16) keeps photos in
the family file box, so this script copies every complete file to
``<filebox>/<subdir>/<room>/<YYYY-MM>/<name>`` (``--subdir`` default ``한데``). The file box's daily
Drive copy (dungae ``filebox-gdrive-sync``, Wiki 서서 RUNBOOK ND-4334) then carries them to Drive.

* Add-only and idempotent. A destination of the same size is already placed; a destination of
  another size is a conflict — counted and reported, never overwritten. The bot names files by
  ``(room, seq)``, so a conflict means something else wrote there.
* A copy goes to ``.<name>.part`` in the destination directory, is fsynced, given the file box's
  owner and mode, then hard-linked to its name (``link`` fails if the name appeared meanwhile —
  nothing is ever replaced; without hard links, a rename after an existence check) and the part
  removed; the directory is fsynced.
* Only names the bot writes are taken: ``<room>`` a relay identifier, ``<YYYY-MM>``, a file name
  without a leading dot (the bot's own ``.part`` files are skipped). Symlinks are never followed on
  either side, and every directory on the way must be a plain directory.
* ``--chat-keep-days N`` (default 0 = keep everything) removes local sealed day files
  ``chat/<room>/<YYYY-MM-DD>.jsonl`` whose KST day is more than N days old. The Drive copy keeps
  730 days (``hande_archive_drive.py``), so N is refused below 730.

One JSON summary line on stdout (counts and at most ten conflict paths, never file contents).
Exit: 0 ok · 1 a copy failed or a conflict exists · 2 usage.
"""

import argparse
import datetime
import errno
import json
import os
import re
import sys
from pathlib import Path

ROOM_RE = re.compile(r'^[A-Za-z0-9_-]{1,64}$')
MONTH_RE = re.compile(r'^\d{4}-(0[1-9]|1[0-2])$')
DAY_FILE_RE = re.compile(r'^(\d{4}-\d{2}-\d{2})\.jsonl$')
DEFAULT_SUBDIR = '한데'
MIN_CHAT_KEEP_DAYS = 730
KST = datetime.timezone(datetime.timedelta(hours=9))
CHUNK = 1 << 20
MAX_LISTED = 10


def plain_dir(path):
    return path.is_dir() and not path.is_symlink()


def candidates(files_root):
    """(room, month, name, path) for every complete file the bot wrote, in a stable order."""
    if not plain_dir(files_root):
        return
    for room in sorted(os.listdir(files_root)):
        room_dir = files_root / room
        if not ROOM_RE.match(room) or not plain_dir(room_dir):
            continue
        for month in sorted(os.listdir(room_dir)):
            month_dir = room_dir / month
            if not MONTH_RE.match(month) or not plain_dir(month_dir):
                continue
            for name in sorted(os.listdir(month_dir)):
                path = month_dir / name
                if name.startswith('.') or path.is_symlink() or not path.is_file():
                    continue
                yield room, month, name, path


def ensure_dirs(root, parts, owner, mode):
    """``root/parts[0]/parts[1]/…``, made one level at a time; every level a plain directory."""
    path = root
    for part in parts:
        path = path / part
        if path.is_symlink():
            raise ValueError('symlink on the way: %s' % path)
        if not path.exists():
            os.mkdir(path, mode)
            os.chmod(path, mode)
            if owner is not None:
                os.chown(path, *owner)
        elif not path.is_dir():
            raise ValueError('not a directory: %s' % path)
    return path


def fsync_dir(path):
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def place_one(src, dest_dir, name, owner, file_mode):
    """'copied', 'present' or 'conflict'. Raises OSError when the copy itself fails."""
    dest = dest_dir / name
    size = os.lstat(src).st_size
    if dest.is_symlink():
        return 'conflict'
    if dest.exists():
        return 'present' if dest.is_file() and dest.stat().st_size == size else 'conflict'
    part = dest_dir / ('.%s.part' % name)
    try:
        os.unlink(part)
    except FileNotFoundError:
        pass
    fd_in = os.open(src, os.O_RDONLY | os.O_NOFOLLOW)
    try:
        fd_out = os.open(part, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        try:
            copied = 0
            while True:
                chunk = os.read(fd_in, CHUNK)
                if not chunk:
                    break
                view = memoryview(chunk)
                while view:
                    n = os.write(fd_out, view)
                    view = view[n:]
                copied += len(chunk)
            if copied != size:
                raise OSError('source changed size while copying: %s' % src)
            if owner is not None:
                os.fchown(fd_out, *owner)
            os.fchmod(fd_out, file_mode)
            os.fsync(fd_out)
        finally:
            os.close(fd_out)
    finally:
        os.close(fd_in)
    if not publish(part, dest):
        return 'conflict'
    fsync_dir(dest_dir)
    return 'copied'


def publish(part, dest):
    """Gives ``part`` its final name without ever replacing one: ``link`` + unlink where hard links
    work (Linux), else ``rename`` after an existence check (Android/Termux has no ``os.link``).
    False when the name exists — the part is removed and nothing else is touched."""
    link = getattr(os, 'link', None)
    if link is not None:
        try:
            link(part, dest)
        except FileExistsError:
            os.unlink(part)
            return False
        except OSError as exc:
            if exc.errno not in (errno.EPERM, errno.EACCES, errno.ENOSYS, errno.EOPNOTSUPP):
                raise
        else:
            os.unlink(part)
            return True
    if os.path.lexists(dest):
        os.unlink(part)
        return False
    os.rename(part, dest)
    return True


def prune_chat(chat_root, keep_days, today, dry_run=False):
    """Removes sealed day files older than ``keep_days`` (by the KST day in the name)."""
    removed = 0
    if keep_days <= 0 or not plain_dir(chat_root):
        return removed
    for room in sorted(os.listdir(chat_root)):
        room_dir = chat_root / room
        if not ROOM_RE.match(room) or not plain_dir(room_dir):
            continue
        for name in sorted(os.listdir(room_dir)):
            match = DAY_FILE_RE.match(name)
            path = room_dir / name
            if not match or path.is_symlink() or not path.is_file():
                continue
            try:
                day = datetime.date.fromisoformat(match.group(1))
            except ValueError:
                continue
            if (today - day).days > keep_days:
                if not dry_run:
                    os.unlink(path)
                removed += 1
    return removed


def run(args, today):
    archive = Path(args.archive_dir)
    filebox = Path(args.filebox)
    summary = {'copied': 0, 'present': 0, 'conflict_count': 0, 'conflicts': [], 'failed': 0, 'errors': [],
               'pruned_chat': 0, 'dry_run': bool(args.dry_run)}
    dest_root = None if args.dry_run else ensure_dirs(filebox, [args.subdir], args.owner, args.dir_mode)
    for room, month, name, path in candidates(archive / 'files'):
        rel = '%s/%s/%s/%s' % (args.subdir, room, month, name)
        if args.dry_run:
            dest = filebox / args.subdir / room / month / name
            summary['present' if dest.exists() else 'copied'] += 1
            continue
        try:
            dest_dir = ensure_dirs(dest_root, [room, month], args.owner, args.dir_mode)
            outcome = place_one(path, dest_dir, name, args.owner, args.file_mode)
        except (OSError, ValueError) as exc:
            summary['failed'] += 1
            if len(summary['errors']) < MAX_LISTED:
                summary['errors'].append('%s: %s' % (rel, exc.__class__.__name__))
            continue
        if outcome == 'conflict':
            summary['conflict_count'] += 1
            if len(summary['conflicts']) < MAX_LISTED:
                summary['conflicts'].append(rel)
        else:
            summary[outcome] += 1
    summary['pruned_chat'] = prune_chat(archive / 'chat', args.chat_keep_days, today, args.dry_run)
    ok = summary['failed'] == 0 and summary['conflict_count'] == 0
    return summary, 0 if ok else 1


def _owner(text):
    match = re.match(r'^(\d{1,10}):(\d{1,10})$', text)
    if not match:
        raise argparse.ArgumentTypeError('--owner must be UID:GID')
    return int(match.group(1)), int(match.group(2))


def _mode(text):
    try:
        value = int(text, 8)
    except ValueError:
        raise argparse.ArgumentTypeError('mode must be octal, e.g. 0644')
    if value & ~0o777:
        raise argparse.ArgumentTypeError('mode must be within 0777')
    return value


def parse_args(argv):
    p = argparse.ArgumentParser(description='Copy archived Hande attachments into the family file box (#1094).')
    p.add_argument('--archive-dir', required=True, help='the bot --archive-dir (absolute)')
    p.add_argument('--filebox', required=True, help='file box root, e.g. …/runtime/uploaded_files (absolute)')
    p.add_argument('--subdir', default=DEFAULT_SUBDIR, help='folder in the file box (default 한데)')
    p.add_argument('--owner', type=_owner, default=None, help='UID:GID of the file box files (root only)')
    p.add_argument('--file-mode', type=_mode, default=0o644)
    p.add_argument('--dir-mode', type=_mode, default=0o755)
    p.add_argument('--chat-keep-days', type=int, default=0,
                   help='remove local sealed day files older than this (0 = keep; >= 730)')
    p.add_argument('--dry-run', action='store_true', help='count only; write and remove nothing')
    args = p.parse_args(argv)
    for flag, value in (('--archive-dir', args.archive_dir), ('--filebox', args.filebox)):
        path = Path(value)
        if not path.is_absolute() or not plain_dir(path):
            p.error('%s must be an existing absolute directory, not a symlink' % flag)
    if not args.subdir or '/' in args.subdir or args.subdir in ('.', '..') or args.subdir.startswith('.'):
        p.error('--subdir must be one plain folder name')
    if args.chat_keep_days and args.chat_keep_days < MIN_CHAT_KEEP_DAYS:
        p.error('--chat-keep-days must be 0 or at least %d (the Drive window)' % MIN_CHAT_KEEP_DAYS)
    return args


def main(argv=None, today_fn=lambda: datetime.datetime.now(KST).date()):
    args = parse_args(sys.argv[1:] if argv is None else argv)
    try:
        summary, code = run(args, today_fn())
    except (OSError, ValueError) as exc:
        print(json.dumps({'error': '%s: %s' % (exc.__class__.__name__, exc)}, ensure_ascii=False))
        return 1
    print(json.dumps(summary, ensure_ascii=False, sort_keys=True))
    return code


if __name__ == '__main__':
    sys.exit(main())
