#!/usr/bin/env python3
"""Hande archive bot watch (#1094 작업 분해 6번, archive host side).

The archive bot keeps an ``archive`` room's messages before it acks them (``ARCHIVE.md``): a write
that fails ends the session and systemd restarts it, so a broken archive shows up as restarts, not
as silence in the room. And a stopped or lagging archive bot pins the relay — application events
have no unconditional prune cap, and attachments are deleted after 60 days no matter what, so a bot
down for weeks loses photos. This watch turns both into owner alerts. Each run reads:

* the bot's systemd unit (``--unit``): ``ActiveState`` and ``NRestarts`` — a unit not active, or a
  restart count higher than at the previous run, is **down**;
* the bot's journal since the previous run: any ``"event":"archive_failed"`` line is **down**
  (counted, the reason is never copied — it can name a room, never content);
* the steward's ``<rooms-dir>/health.json`` (``--health``): missing, or ``updated`` older than
  ``--stale-minutes`` while the unit is active, is **down**; an ``archive`` room ``halted`` is
  **down**; the relay ``unreachable`` for longer than ``--lag-minutes`` is **lag**;
* with ``--relay-db`` (the relay's SQLite file, opened read-only; only on the active relay host)
  and ``--device`` (the archive bot's device id): for each open room the device is a member of, the
  oldest application event past its cursor (or past its join) — older than ``--lag-minutes`` is
  **lag**. A missing database skips this probe (a standby host).

States reuse ``homeserver_watchdog.advance`` (debounce ``--threshold`` runs, re-alert every
``--realert-hours``, retry a failed spool write): ``up`` → ``archive_recovered``, lag (the ``edge``
slot) → ``archive_lag``, down (the ``host_down`` slot) → ``archive_down``. Records are push-spool
``health-alert`` with tier ``notice`` — delivered at once; this is not an outage of the chat itself.

Exit: 0 whenever the run worked (whatever the bot state) · 1 state or spool I/O failed · 2 usage.
"""

import argparse
import json
import re
import sqlite3
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import homeserver_watchdog as hw  # noqa: E402
from push_spool import write_spool_record  # noqa: E402

UP, LAG, DOWN = hw.UP, hw.EDGE, hw.HOST_DOWN
STATE_LABEL = {UP: 'up', LAG: 'lagging', DOWN: 'down'}
ALERT_CODES = {UP: 'archive_recovered', LAG: 'archive_lag', DOWN: 'archive_down'}
ALERT_TIERS = {UP: 'notice', LAG: 'notice', DOWN: 'notice'}
DEFAULT_STATE = '/var/lib/hande-archive-watch/state.json'
DEFAULT_UNIT = 'hande-archive-bot.service'
ID_RE = re.compile(r'^[A-Za-z0-9_-]{1,64}$')
UNIT_RE = re.compile(r'^[A-Za-z0-9@_.:-]{1,128}\.service$')
FAILED_MARK = '"event":"archive_failed"'

LAG_SQL = """
SELECT m.room, MIN(e.created_at)
  FROM mls_members m
  JOIN mls_rooms r ON r.room = m.room AND r.closed_at IS NULL
  LEFT JOIN mls_cursors c ON c.room = m.room AND c.device = m.device
  JOIN mls_events e ON e.room = m.room AND e.kind = 'application'
       AND e.seq > COALESCE(c.seq, m.added_seq) AND e.device != m.device
 WHERE m.device = ?
 GROUP BY m.room
"""


# --- probes (each injectable) ---------------------------------------------------------

def systemd_unit(unit):
    """{'active': bool, 'restarts': int|None} from ``systemctl show``."""
    try:
        out = subprocess.run(['systemctl', 'show', unit, '-p', 'ActiveState', '-p', 'NRestarts'],
                             capture_output=True, text=True, timeout=20, check=False).stdout
    except (OSError, subprocess.TimeoutExpired):
        return {'active': False, 'restarts': None, 'detail': 'systemctl unavailable'}
    values = dict(line.split('=', 1) for line in out.splitlines() if '=' in line)
    restarts = values.get('NRestarts', '')
    return {'active': values.get('ActiveState') == 'active',
            'restarts': int(restarts) if restarts.isdigit() else None,
            'detail': 'ActiveState=%s' % (values.get('ActiveState') or '?')}


def journal_failures(unit, since):
    """Count of ``archive_failed`` events the unit logged since ``since`` (epoch seconds)."""
    try:
        out = subprocess.run(['journalctl', '-u', unit, '--since', '@%d' % int(since), '-o', 'cat', '--no-pager'],
                             capture_output=True, text=True, timeout=30, check=False).stdout
    except (OSError, subprocess.TimeoutExpired):
        return None
    return sum(1 for line in out.splitlines() if FAILED_MARK in line.replace(' ', ''))


def read_health(path):
    p = Path(path)
    if p.is_symlink() or not p.is_file():
        return None
    try:
        data = json.loads(p.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) else None


def relay_lag(db_path, device, now):
    """{room: seconds the oldest unarchived message has waited}; None when the DB is absent."""
    if not Path(db_path).is_file():
        return None
    conn = sqlite3.connect('file:%s?mode=ro' % db_path, uri=True, timeout=5)
    try:
        rows = conn.execute(LAG_SQL, (device,)).fetchall()
    finally:
        conn.close()
    return {room: max(0, now - oldest) for room, oldest in rows if oldest is not None}


# --- decision -------------------------------------------------------------------------

def classify(now, prev_restarts, unit, failures, health, lag, args):
    """(state, [reason, …]). Reasons are short fixed phrases plus room ids and numbers only."""
    down, lagging = [], []
    if not unit['active']:
        down.append('service not active (%s)' % unit.get('detail', '?'))
    if unit.get('restarts') is not None and prev_restarts is not None and unit['restarts'] > prev_restarts:
        down.append('restarted %d time(s)' % (unit['restarts'] - prev_restarts))
    if failures:
        down.append('archive_failed x%d' % failures)
    if health is None:
        down.append('health.json missing or unreadable')
    else:
        updated = health.get('updated')
        if unit['active'] and isinstance(updated, (int, float)) and now - updated > args.stale_minutes * 60:
            down.append('health.json stale %s' % hw.human_duration(now - updated))
        for room in health.get('rooms') or []:
            if isinstance(room, dict) and room.get('mode') == 'archive' and room.get('halted'):
                down.append('room %s halted (%s)' % (room.get('room'), room.get('halt_reason') or '?'))
        relay = health.get('relay') if isinstance(health.get('relay'), dict) else {}
        since = relay.get('since')
        if relay.get('state') == 'unreachable' and isinstance(since, (int, float)) \
                and now - since > args.lag_minutes * 60:
            lagging.append('relay unreachable %s' % hw.human_duration(now - since))
    for room, waited in sorted((lag or {}).items()):
        if waited > args.lag_minutes * 60:
            lagging.append('room %s oldest unarchived %s' % (room, hw.human_duration(waited)))
    if down:
        return DOWN, down + lagging
    if lagging:
        return LAG, lagging
    return UP, []


def alert_text(node, alert, now, reasons):
    head = 'hande archive [%s]: ' % node
    state = alert['state']
    if state == UP:
        outage = alert.get('since', now) - alert.get('previous_since', now)
        body = 'RECOVERED — 기록 봇 정상 (was %s for %s)' % (
            STATE_LABEL.get(alert.get('previous_state'), 'down'), hw.human_duration(outage))
    else:
        label = 'DOWN — 기록 봇이 기록하지 못함' if state == DOWN else 'LAGGING — 기록이 밀림'
        body = '%s: %s' % (label, '; '.join(reasons) or '?')
        if alert['kind'] != 'transition':
            body += ' (since %s)' % hw.iso(alert['since'])
    return (head + body)[:hw.MAX_TEXT]


def spool_alert(spool, node, alert, text, now):
    code = alert['code']
    marker = 'transition' if alert['kind'] == 'transition' else str(int(now))
    record = {'version': 1, 'event': 'health-alert', 'code': code, 'kind': alert['kind'], 'node': node,
              'recipient': 'owner', 'ts': hw.iso(now), 'status': STATE_LABEL[alert['state']],
              'tier': ALERT_TIERS[alert['state']], 'text': text,
              'dedup': 'hande-archive-watch:%s:%d:%s' % (code, int(alert['since']), marker)}
    return write_spool_record(spool, 'health-alert-%s-%d.json' % (code, int(now * 1000)), record)


def run(args, now, unit_fn=systemd_unit, journal_fn=journal_failures, lag_fn=relay_lag):
    path = Path(args.state)
    prev = hw.read_state(path)
    prev_unit = prev.get('unit') if isinstance(prev.get('unit'), dict) else {}
    prev_restarts = prev_unit.get('restarts') if isinstance(prev_unit.get('restarts'), int) else None
    since = prev.get('updated') if isinstance(prev.get('updated'), (int, float)) else now - 600
    unit = unit_fn(args.unit)
    failures = journal_fn(args.unit, since)
    health = read_health(args.health)
    lag = lag_fn(args.relay_db, args.device, now) if args.relay_db else None
    candidate, reasons = classify(now, prev_restarts, unit, failures, health, lag, args)
    state, alert = hw.advance(prev, candidate, now, args.threshold, args.realert_hours * 3600,
                              alert_codes=ALERT_CODES)
    state['unit'] = {'restarts': unit.get('restarts') if unit.get('restarts') is not None else prev_restarts}
    state['reasons'] = reasons
    summary = {'candidate': STATE_LABEL[candidate], 'confirmed': STATE_LABEL.get(state['state']),
               'reasons': reasons, 'alert': None}
    code = 0
    if alert is not None:
        text = alert_text(args.node, alert, now, reasons)
        try:
            summary['alert'] = spool_alert(args.spool, args.node, alert, text, now)
        except (OSError, ValueError):
            state['pending'] = alert['code']
            code = 1
    try:
        hw.write_state(path, state)
    except (OSError, ValueError):
        code = 1
    return summary, code


def parse_args(argv):
    p = argparse.ArgumentParser(description='Watch the Hande archive bot (#1094).')
    p.add_argument('--health', required=True, help='<rooms-dir>/health.json of the archive steward')
    p.add_argument('--spool', required=True, help='push spool directory')
    p.add_argument('--node', required=True)
    p.add_argument('--unit', default=DEFAULT_UNIT)
    p.add_argument('--state', default=DEFAULT_STATE)
    p.add_argument('--relay-db', help='relay native-mls-v2.db (read-only); omit on a host without it')
    p.add_argument('--device', help='archive bot device id (needed with --relay-db)')
    p.add_argument('--lag-minutes', type=int, default=120)
    p.add_argument('--stale-minutes', type=int, default=10)
    p.add_argument('--threshold', type=int, default=3)
    p.add_argument('--realert-hours', type=float, default=6)
    args = p.parse_args(argv)
    if not ID_RE.match(args.node):
        p.error('--node must be an identifier')
    if not UNIT_RE.match(args.unit):
        p.error('--unit must be a .service name')
    if args.relay_db and not (args.device and ID_RE.match(args.device)):
        p.error('--relay-db needs --device <archive device id>')
    if args.threshold < 1 or args.lag_minutes < 1 or args.stale_minutes < 1 or args.realert_hours <= 0:
        p.error('--threshold, --lag-minutes, --stale-minutes and --realert-hours must be positive')
    return args


def main(argv=None, clock=time.time, **probes):
    args = parse_args(sys.argv[1:] if argv is None else argv)
    summary, code = run(args, clock(), **probes)
    print(json.dumps(summary, ensure_ascii=False, sort_keys=True))
    return code


if __name__ == '__main__':
    sys.exit(main())
