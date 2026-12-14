#!/usr/bin/env python3
"""M5 acceptance smoke (#177 §4): the native MLS bot as a third leaf.

Go v2 relay + two real browser contexts (a-1, b-1) + one bot process
(bot-1) in one MLS room, with the device policy chain ON (roster enforced on
every commit). A first relay runs -access-mode disabled (no caller auth, the
pre-C1 local-dev posture). A second relay then runs -access-mode required
(review C1): every contract route must carry a CF Access JWT whose sub equals
the acting device's policy subject. Its test issuer is a local ES256 key
published as a JWKS file (the same shape server_auth_test.go mints); the
harness acts for a browser device with Bearer tokens (the relay's fallback
header) while the bot reads a token file (--access-jwt-file) that the harness
rotates underneath it.

Proven here:
  b. bot publishes a key package; the browser creator consumes it and adds the
     bot in the room's CREATION commit (an actor roster seeds there, so a new
     actor must be in it), sends the targeted Welcome; the bot joins from it
     like any other leaf.
  c. text round-trips: a-1 → bot echo → b-1, b-1 → bot echo → a-1. The bot
     encrypts with client_id == its device identity (review H1: the pinless
     receivers enforce AAD client_id == MLS-authenticated sender device) and
     the browsers accept its messages — attribution holds for a non-browser
     leaf speaking the exact same facade.
  d. one 256 KiB attachment crosses as a single MLS application message in
     each direction (b-1 → bot → a-1); the wire cost is measured and reported
     (facade bound raised from 16 KiB this slice).
  e. negative control: the bot is told to watch a second room it is never
     invited to ('family-private'). It must never receive a Welcome, never
     join, never decrypt, and never POST there — the relay shows zero
     bot-authored events in that room.
  f. caller auth required (second relay): no token and garbage tokens are a
     bare 401, a valid token for a foreign subject is an opaque
     403 device_subject_mismatch, /v2/health stays open, and the bot works
     from a token file end to end: it publishes before its device is enrolled
     (the pre-enrollment 403 must be retried, not fatal), joins from the
     targeted Welcome, echoes; when the file rotates to an expired assertion
     (the relay allows 60 s leeway, so the smoke mints one born expired) the
     bot announces auth_wait once and keeps polling, and it recovers without
     a restart the moment the file carries a fresh token — the file is
     re-read per request.

  w. relay watch (#755): on the first relay the bot reports `relay_watch`
     mode watch (GET /v2/watch between rounds) and never falls back to
     polling; the echoes and the private-room cursor above arrive through it.

Transport is the harness (python HTTP to the relay); MLS state lives in the
browser workers and in the bot process — same split as the v2 relay smoke.

Usage:
  python archive/native-mls/tests/native_mls_bot_smoke.py \
      --bundle artifacts/mls-pkg --relay-binary artifacts/native-mls-relay \
      --devices-binary artifacts/native-devices \
      --bot-binary archive/native-mls/bot/target/debug/native-mls-bot
"""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import tempfile
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature
from playwright.sync_api import sync_playwright

ROOM = 'family'
PRIVATE = 'family-private'  # the room the bot must never enter
AUTH_ROOM = 'ops-auth'      # the required-mode relay's room (fresh topology)
# The test CF Access team + application AUD tag (relay flags -access-issuer /
# -access-audience; the minted claims must match both).
ISSUER = 'https://bot-smoke.cloudflareaccess.com'
AUDIENCE = 'native-mls-v2-relay-bot-smoke'
ATTACHMENT_BYTES = 262144  # the M5 acceptance bound: one 256 KiB attachment
CSP = ("default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; worker-src 'self'; "
       "connect-src 'self'; base-uri 'none'; frame-ancestors 'none'")


# §3.6 binding frames: encrypt = u32 LE len ‖ room ‖ u32 LE len ‖ client ‖
# plaintext; decrypt = u32 LE len ‖ room ‖ ciphertext. The worker is a byte
# passthrough, so the harness frames per message (same as the relay smoke).
def bound(client, plaintext, room=ROOM):
    out = bytearray()
    for part in (room.encode(), client.encode()):
        out += len(part).to_bytes(4, 'little') + part
    return list(out + bytes(plaintext))


def sealed(ciphertext, room=ROOM):
    part = room.encode()
    return list(len(part).to_bytes(4, 'little') + part + bytes(ciphertext))


def b64(data):
    return base64.b64encode(bytes(data)).decode()


class Relay:
    """The v2 relay binary on a loopback port. Default posture: policy on,
    caller auth off. With required_jwks the relay runs -access-mode required
    and binds every contract route to a CF Access subject instead."""

    def __init__(self, binary, data_dir, log_dir, device_state, required_jwks=None, log_name='relay.log'):
        self.binary, self.data_dir, self.log_dir = binary, data_dir, log_dir
        self.device_state = device_state
        self.required_jwks, self.log_name = required_jwks, log_name
        self.proc = None

    def start(self):
        with socket.socket() as probe:
            probe.bind(('127.0.0.1', 0))
            self.port = probe.getsockname()[1]
        argv = [str(self.binary), '-addr', f'127.0.0.1:{self.port}', '-data-dir', str(self.data_dir),
                '-device-state', str(self.device_state)]
        if self.required_jwks is None:
            argv += ['-access-mode', 'disabled']
        else:
            argv += ['-access-mode', 'required', '-access-issuer', ISSUER,
                     '-access-audience', AUDIENCE, '-access-jwks', str(self.required_jwks)]
        log = open(self.log_dir / self.log_name, 'wb')
        self.proc = subprocess.Popen(argv, stdout=log, stderr=subprocess.STDOUT)
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            if self.proc.poll() is not None:
                raise RuntimeError(
                    f'relay exited early: {(self.log_dir / self.log_name).read_text(errors="replace")[-800:]}')
            try:
                # The health route is unauthenticated even with -access-mode
                # required, so this probe doubles as that contract check.
                if self.http('GET', '/v2/health')[0] == 200:
                    return
            except OSError:
                pass
            time.sleep(0.1)
        raise RuntimeError('relay health deadline')

    def stop(self):
        if self.proc and self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.proc.kill()

    def http(self, method, path, body=None, headers=None):
        data = None if body is None else json.dumps(body).encode()
        req = urllib.request.Request(f'http://127.0.0.1:{self.port}{path}', data=data, method=method,
                                     headers={'Content-Type': 'application/json'} if data else {})
        if headers:
            for name, value in headers.items():
                req.add_header(name, value)
        try:
            with urllib.request.urlopen(req, timeout=30) as resp:
                self.last_headers = dict(resp.headers.items())
                return resp.status, json.loads(resp.read() or b'{}')
        except urllib.error.HTTPError as err:
            self.last_headers = dict(err.headers.items())
            return err.code, json.loads(err.read() or b'{}')


class Policy:
    """The owner CLI (native-devices) over one policy chain directory."""

    def __init__(self, binary, state_dir, work_dir):
        self.binary, self.state_dir, self.work_dir = binary, state_dir, work_dir
        self.revision = 0

    def run(self, args):
        run = subprocess.run([str(self.binary), '-device-state', str(self.state_dir), *args],
                             capture_output=True, text=True, timeout=30)
        assert run.returncode == 0, (args, run.stderr)
        return json.loads(run.stdout)

    def mutate(self, args, expected):
        view = self.run([*args, '-expected-revision', str(expected)])
        assert view['revision'] == expected + 1, (args, view)
        self.revision = view['revision']
        return view

    def evidence_file(self, payload):
        path = self.work_dir / f'candidate-{secrets_hex()}.json'
        path.write_text(json.dumps(payload))
        path.chmod(0o600)
        return path


def secrets_hex():
    return os.urandom(6).hex()


class TestIssuer:
    """A stand-in CF Access team: one ES256 key published as a JWKS file and
    short-lived tokens per subject — the same mint shape as
    server_auth_test.go (JOSE raw r||s signature over SHA256 of the signing
    input; aud is the list form CF Access uses)."""

    def __init__(self):
        self.key = ec.generate_private_key(ec.SECP256R1())
        self.kid = 'smoke-es256'

    @staticmethod
    def _b64url(raw):
        return base64.urlsafe_b64encode(raw).rstrip(b'=').decode()

    def jwks(self):
        nums = self.key.public_key().public_numbers()
        jwk = {'kty': 'EC', 'crv': 'P-256', 'kid': self.kid, 'alg': 'ES256', 'use': 'sig',
               'x': self._b64url(nums.x.to_bytes(32, 'big')),
               'y': self._b64url(nums.y.to_bytes(32, 'big'))}
        return json.dumps({'keys': [jwk]})

    def mint(self, sub, lifetime=600):
        now = int(time.time())
        header = {'alg': 'ES256', 'typ': 'JWT', 'kid': self.kid}
        claims = {'iss': ISSUER, 'aud': [AUDIENCE], 'sub': sub, 'iat': now, 'nbf': now, 'exp': now + lifetime}
        signing_input = (self._b64url(json.dumps(header).encode()) + '.' +
                         self._b64url(json.dumps(claims).encode())).encode()
        der = self.key.sign(signing_input, ec.ECDSA(hashes.SHA256()))
        r, s = decode_dss_signature(der)
        return signing_input.decode() + '.' + self._b64url(r.to_bytes(32, 'big') + s.to_bytes(32, 'big'))


class Bot:
    """The bot process; its stdout is a JSON-line protocol (session.rs)."""

    def __init__(self, binary, relay, room, device, watch_room=None, jwt_file=None, state_file=None):
        argv = [str(binary), f'http://127.0.0.1:{relay.port}', 'session', room, device]
        if watch_room:
            argv += [watch_room, '--watch']
        if jwt_file:
            # Flag position is free (main.rs extracts it anywhere): the token
            # file is re-read per request, so the harness can rotate it.
            argv += ['--access-jwt-file', str(jwt_file)]
        if state_file:
            # Persistent identity (M5 후속): the bot resumes its MLS state,
            # cursor and echo counter from this file across restarts.
            argv += ['--state-file', str(state_file)]
        self.proc = subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.lines = []
        self.lock = threading.Condition()
        self.reader = threading.Thread(target=self._read, daemon=True)
        self.reader.start()
        # Highest echo seq this instance has already waited for: wait_for
        # rescans the whole line history, so a same-length predecessor would
        # match instantly and race the sync that follows the wait (CI-M8).
        self.echo_seq = 0

    def _read(self):
        for raw in self.proc.stdout:
            try:
                line = json.loads(raw)
            except json.JSONDecodeError:
                line = {'event': 'bad_line', 'raw': raw.decode(errors='replace')}
            with self.lock:
                self.lines.append(line)
                self.lock.notify_all()

    def wait_for(self, predicate, timeout=60):
        deadline = time.monotonic() + timeout
        with self.lock:
            while True:
                for line in self.lines:
                    if predicate(line):
                        return line
                if self.proc.poll() is not None:
                    stderr = self.proc.stderr.read().decode(errors='replace')[-500:]
                    raise AssertionError(
                        f'bot exited {self.proc.returncode} while waiting; stderr: {stderr}; got {self.lines}')
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise AssertionError(f'bot line timeout; got {self.lines}')
                self.lock.wait(remaining)

    def wait_echo(self, size, timeout=60):
        """Wait for the NEXT echo of `size` bytes — strictly newer than every
        echo this instance already waited for. Plain `wait_for` would also
        match an equal-length earlier echo ('after second commit' and
        'after poison commit' are both 19 bytes), returning before the relay
        has the new echo at all."""
        line = self.wait_for(lambda line: line.get('event') == 'echo'
                             and line.get('bytes') == size
                             and line.get('seq', 0) > self.echo_seq, timeout=timeout)
        self.echo_seq = max(self.echo_seq, line['seq'])
        return line

    def latest_status(self, room):
        with self.lock:
            statuses = [line for line in self.lines if line.get('event') == 'status']
        for line in reversed(statuses):
            for entry in line['rooms']:
                if entry['room'] == room:
                    return entry
        raise AssertionError(f'no bot status for {room}; got {self.lines}')

    def assert_clean(self, allow=()):
        """No contract violations over the whole session (`allow` names the
        events a step deliberately provoked, e.g. the poison step's
        `undecryptable`)."""
        with self.lock:
            lines = list(self.lines)
        bad = [line for line in lines if line.get('event') in
               ('bad_line', 'echo_dropped', 'undecryptable', 'echo_conflict', 'rejected',
                'echo_client_id_reuse', 'ack_refused', 'commit_refused', 'halted', 'history_gap') and line.get('event') not in allow]
        assert not bad, bad
        return lines

    def stop(self):
        """SIGTERM a bot that is still running and require it to die of that
        signal (review 2 L: a bot that had already exited — or needed the
        SIGKILL fallback — must fail the step, not pass as a clean exit)."""
        was_running = self.proc.poll() is None
        forced = False
        if was_running:
            self.proc.send_signal(signal.SIGTERM)
            try:
                self.proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                forced = True
                self.proc.kill()
                self.proc.wait(timeout=10)
        stderr = self.proc.stderr.read().decode(errors='replace')
        assert 'panic' not in stderr, stderr[-800:]
        rc = self.proc.returncode
        assert was_running, f'bot had already exited with {rc} before stop(); stderr: {stderr[-800:]}'
        assert not forced, f'bot ignored SIGTERM for 10s and needed SIGKILL (exit {rc})'
        # No SIGTERM handler is installed: the kernel reports the signal.
        assert rc == -signal.SIGTERM, f'bot exit {rc}, expected death by SIGTERM; stderr: {stderr[-800:]}'
        return rc

    def kill(self):
        """SIGKILL now (review 2 CI-M8): no graceful round, no drain — the
        crash-window scenario. Consumes the pipes like stop() and, like it,
        requires the bot to have been alive to kill."""
        was_running = self.proc.poll() is None
        if was_running:
            self.proc.kill()
            self.proc.wait(timeout=10)
        stderr = self.proc.stderr.read().decode(errors='replace')
        assert 'panic' not in stderr, stderr[-800:]
        rc = self.proc.returncode
        assert was_running, f'bot had already exited with {rc} before kill(); stderr: {stderr[-800:]}'
        assert rc == -signal.SIGKILL, f'bot exit {rc}, expected death by SIGKILL'
        return rc


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--bundle', required=True, type=Path)
    parser.add_argument('--relay-binary', required=True, type=Path)
    parser.add_argument('--devices-binary', required=True, type=Path)
    parser.add_argument('--bot-binary', required=True, type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    repo = Path(__file__).resolve().parents[2]  # archive/
    (repo / 'artifacts').mkdir(mode=0o700, exist_ok=True)
    evidence = Path(tempfile.mkdtemp(prefix='native-v2-bot-', dir=repo / 'artifacts'))
    paths = {'/': repo / 'experiments/openmls-browser/web/index.html'}
    for name in ['main.js', 'worker.js', 'durable-worker.js', 'enroll.js']:
        paths['/' + name] = repo / 'experiments/openmls-browser/web' / name
    for name in ['family_mls_browser_experiment.js', 'family_mls_browser_experiment_bg.wasm']:
        paths['/pkg/' + name] = args.bundle / name
    assets = {}
    for route, path in paths.items():
        st = path.lstat()
        if not path.is_file() or path.is_symlink() or st.st_nlink != 1 or st.st_size > 32 * 1024 * 1024:
            raise RuntimeError('unsafe or oversized asset')
        assets[route] = path.read_bytes()
    receipt = {'synthetic_only': True, 'durable_state': False,
               'transport': 'python harness HTTP to the v2 relay; MLS state in browser workers and the bot process',
               'relay_auth': 'two relays, same policy posture (device policy ON): relay one -access-mode disabled '
                             '(local dev), relay two -access-mode required (review C1) with a test ES256 issuer '
                             '(JWKS file) — the harness acts for a browser device via Authorization: Bearer and '
                             'the bot carries Cf-Access-Jwt-Assertion from --access-jwt-file, re-read per request',
               'checks': {}, 'attachment': {}}

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            path = self.path.split('?', 1)[0]  # 실제 서버처럼 질의 문자열(?v=…)은 무시한다(#1060)
            if self.headers.get('Host') != expected_host or path not in assets:
                self.send_error(404)
                return
            body = assets[path]
            self.send_response(200)
            self.send_header('Content-Type', 'application/wasm' if path.endswith('.wasm') else
                             'text/javascript' if path.endswith('.js') else 'text/html')
            self.send_header('Content-Length', str(len(body)))
            self.send_header('Cache-Control', 'no-store')
            self.send_header('X-Content-Type-Options', 'nosniff')
            self.send_header('Content-Security-Policy', CSP)
            self.end_headers()
            self.wfile.write(body)

    server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
    expected_host = f'127.0.0.1:{server.server_port}'
    threading.Thread(target=server.serve_forever, daemon=True).start()

    relay_dir = evidence / 'relay-data'
    policy_state = evidence / 'device-policy'
    policy_state.mkdir(mode=0o700)
    policy = Policy(args.devices_binary.resolve(), policy_state, evidence)
    view = policy.run(['-init'])
    assert view['revision'] == 1 and view['devices'] == [], view
    policy.revision = 1
    relay = Relay(args.relay_binary.resolve(), relay_dir, evidence, policy_state)

    def member_wire(devices):
        return [{'device': d, 'actor': d.split('-')[0]} for d in sorted(devices)]

    try:
        relay.start()
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch()
            receipt['browser'] = browser.version

            class Browser:
                """A real chromium context doing MLS in its worker; per-room
                cursor/epoch/joined like a real multi-room client."""

                def __init__(self, dev, relay):
                    self.dev = dev
                    self.relay = relay  # each browser talks to its own relay instance
                    self.context = browser.new_context()
                    self.page = self.context.new_page()
                    self.page.goto('http://' + expected_host)
                    # predicate must be a function: bare expressions are compiled
                    # by playwright into the page, where CSP blocks them.
                    self.page.wait_for_function('() => window.ready === true')
                    self.page.evaluate("spawn('main')")
                    self.cursor = {}
                    self.epoch = {}
                    self.joined = {}
                    self.serial = 0
                    # Caller auth for -access-mode required relays: when set,
                    # every harness request acts with these headers (the relay
                    # accepts the assertion on Authorization: Bearer too).
                    self.auth_headers = None
                    self.call('init', dev)
                    self.key_hex = bytes(self.call('public_key')).hex()

                def call(self, method, argument=None):
                    value = self.page.evaluate('([m, a]) => call("main", m, a)', [method, argument])
                    assert value['ok'] is True, (self.dev, method, value)
                    return value.get('result')

                def client_id(self, label):
                    self.serial += 1
                    return f'{self.dev}-{self.serial}-{label}'

                def publish_key_package(self, room=ROOM):
                    package = self.call('key_package')
                    status, body = self.relay.http('POST', f'/v2/rooms/{room}/keypackages',
                                                   {'device': self.dev, 'packages': [{'ref': 'kp-1', 'bytes': b64(package)}]},
                                                   headers=self.auth_headers)
                    assert status == 201, (self.dev, status, body)

                def post(self, kind, data, client_id, room, targets=None, members=None):
                    body = {'device': self.dev, 'client_id': client_id, 'kind': kind,
                            'epoch': self.epoch.get(room, 0), 'bytes': b64(data)}
                    if targets:
                        body['targets'] = targets
                    if members is not None:
                        body['members'] = members
                    return self.relay.http('POST', f'/v2/rooms/{room}/events', body, headers=self.auth_headers)

                def post_ok(self, kind, data, label, room, targets=None, members=None):
                    status, body = self.post(kind, data, self.client_id(label), room, targets, members)
                    assert status == 201, (self.dev, kind, status, body)
                    self.epoch[room] = body['epoch']
                    return body

                def sync(self, room=ROOM):
                    """Apply the room's new events in total order; return the
                    application plaintexts decrypted along the way."""
                    status, body = self.relay.http('GET', f'/v2/rooms/{room}/events?device={self.dev}'
                                                   f'&after={self.cursor.get(room, 0)}', headers=self.auth_headers)
                    assert status == 200, (self.dev, room, status, body)
                    plain = []
                    for ev in body['events']:
                        self.cursor[room] = max(self.cursor.get(room, 0), ev['seq'])
                        if ev['device'] == self.dev:
                            # Own echo: MLS never processes own messages; our own
                            # commit echo is where the pending commit merges.
                            if ev['kind'] == 'commit' and self.joined.get(room) == 'pending':
                                self.call('merge_pending')
                                self.joined[room] = True
                            continue
                        data = list(base64.b64decode(ev['bytes']))
                        if not self.joined.get(room):
                            if ev['kind'] == 'welcome':
                                self.call('join', data)
                                self.joined[room] = True
                            continue  # pre-Welcome events are not ours to read
                        if ev['kind'] == 'commit':
                            self.call('commit', data)
                        elif ev['kind'] == 'welcome':
                            raise AssertionError(f'{self.dev} got a Welcome not targeted at it: {ev}')
                        else:
                            plain.append(bytes(self.call('decrypt', sealed(data, room=room))))
                    self.epoch[room] = body['epoch']
                    return plain

                def add(self, target, room, roster):
                    """Consume target's key package, commit the add, send the
                    targeted Welcome (the v2 relay invite flow)."""
                    status, kp = self.relay.http('GET', f'/v2/rooms/{room}/keypackages?device={target.dev}&consumer={self.dev}',
                                                 headers=self.auth_headers)
                    assert status == 200, (target.dev, status, kp)
                    framed = bytes(self.call('invite_with_commit', list(base64.b64decode(kp['bytes']))))
                    size = int.from_bytes(framed[:4], 'little')
                    commit, welcome = framed[4:4 + size], framed[4 + size:]
                    self.joined[room] = 'pending'
                    self.post_ok('commit', list(commit), f'add-{target.dev}', room, members=member_wire(roster))
                    plain = self.sync(room)
                    assert self.joined[room] is True, (self.dev, 'own commit echo not reached')
                    self.post_ok('welcome', list(welcome), f'welcome-{target.dev}', room, targets=[target.dev])
                    return plain

            a1, b1 = Browser('a-1', relay), Browser('b-1', relay)

            # --- enrollment: one device per actor, owner CLI alone (no UI
            # --- approvals needed for first devices; the bot joins the same way).
            for dev_obj, actor in [(a1, 'a'), (b1, 'b')]:
                policy.mutate(['-enroll-first', '-input', str(policy.evidence_file(
                    {'device_id': dev_obj.dev, 'actor': actor, 'subject': f'person-{actor}',
                     'signing_key': dev_obj.key_hex}))], policy.revision)

            # --- the bot session starts before anyone invites it: it publishes
            # --- its key package and waits.
            bot = Bot(args.bot_binary, relay, ROOM, 'bot-1', PRIVATE)
            identity = bot.wait_for(lambda line: line.get('event') == 'identity')
            assert identity['room'] == ROOM and identity['watch_room'] == PRIVATE, identity
            policy.mutate(['-enroll-first', '-input', str(policy.evidence_file(
                {'device_id': 'bot-1', 'actor': 'bot', 'subject': 'person-bot',
                 'signing_key': identity['public_key']}))], policy.revision)
            ready = bot.wait_for(lambda line: line.get('event') == 'ready')
            assert ready['key_ref'], ready

            # --- b. creation commit: a-1 adds b-1 AND bot-1 in one commit — an
            # --- actor roster seeds from the room's first commit, so the bot's
            # --- new actor 'bot' must be in it — then one multi-target Welcome.
            b1.publish_key_package()
            a1.call('create')
            a1.joined[ROOM] = True
            roster = ['a-1', 'b-1', 'bot-1']
            status, kp_bot = relay.http('GET', f'/v2/rooms/{ROOM}/keypackages?device=bot-1&consumer=a-1')
            assert status == 200 and kp_bot['bytes'], (status, kp_bot)
            status, kp_b1 = relay.http('GET', f'/v2/rooms/{ROOM}/keypackages?device=b-1&consumer=a-1')
            assert status == 200 and kp_b1['bytes'], (status, kp_b1)
            both = base64.b64decode(kp_b1['bytes']) + base64.b64decode(kp_bot['bytes'])
            framed = bytes(a1.call('invite_with_commit', list(both)))
            size = int.from_bytes(framed[:4], 'little')
            commit, welcome = framed[4:4 + size], framed[4 + size:]
            a1.joined[ROOM] = 'pending'
            a1.post_ok('commit', list(commit), 'add-b1-bot', ROOM, members=member_wire(roster))
            a1.sync(ROOM)
            assert a1.joined[ROOM] is True, 'own commit echo not reached'
            a1.post_ok('welcome', list(welcome), 'welcome-b1-bot', ROOM, targets=['b-1', 'bot-1'])
            receipt['checks']['bot_added_in_creation_commit_and_welcomed'] = True

            plain = b1.sync()
            assert plain == [] and b1.joined.get(ROOM), (plain, b1.joined)
            assert b1.epoch[ROOM] == 1, b1.epoch
            joined = bot.wait_for(lambda line: line.get('event') == 'joined' and line.get('room') == ROOM)
            assert joined['epoch'] == 1, joined
            receipt['checks']['bot_joins_from_targeted_welcome'] = True

            # --- c. text round-trips through the bot's echo, both directions.
            text_a, text_b = '안녕 봇'.encode(), 'ping from b1'.encode()
            a1.post_ok('application', a1.call('encrypt', bound(a1.dev, list(text_a))), a1.client_id('t1'), ROOM)
            b1.post_ok('application', b1.call('encrypt', bound(b1.dev, list(text_b))), b1.client_id('t2'), ROOM)
            bot.wait_echo(len(text_a))
            bot.wait_echo(len(text_b))
            seen_b1 = b1.sync()
            assert seen_b1 == [text_a, text_a, text_b], seen_b1  # a-1's text, its echo, own echo
            seen_a1 = a1.sync()
            assert seen_a1 == [text_b, text_a, text_b], seen_a1  # b-1's text, echoes of both
            receipt['checks']['three_leaf_text_roundtrip_with_bot_echo'] = True

            # --- d. one 256 KiB attachment: b-1 → bot echo → a-1, in a single
            # --- MLS application message each hop.
            attachment = bytearray(os.urandom(ATTACHMENT_BYTES))
            ciphertext = bytes(b1.call('encrypt', bound(b1.dev, list(attachment))))
            assert len(ciphertext) > ATTACHMENT_BYTES, len(ciphertext)
            status, posted = relay.http('POST', f'/v2/rooms/{ROOM}/events',
                                        {'device': 'b-1', 'client_id': b1.client_id('attach'),
                                         'kind': 'application', 'epoch': b1.epoch[ROOM], 'bytes': b64(ciphertext)})
            assert status == 201, (status, posted)
            bot.wait_for(lambda line: line.get('event') == 'application' and line.get('bytes') == ATTACHMENT_BYTES)
            bot.wait_echo(ATTACHMENT_BYTES)
            echo_seen = a1.sync()
            assert echo_seen[-1] == bytes(attachment), 'a-1 must read the bot-echoed attachment byte-exact'
            assert a1.sync() == [], 'no duplicate delivery'
            receipt['attachment'] = {
                'plaintext': ATTACHMENT_BYTES,
                'browser_ciphertext': len(ciphertext),
                'mls_overhead': len(ciphertext) - ATTACHMENT_BYTES,
                'relay_event_b64_chars': len(b64(ciphertext)),
                'echo_verified_sha256': hashlib.sha256(echo_seen[-1]).hexdigest(),
            }
            receipt['checks']['attachment_256kib_single_mls_message_roundtrip'] = True

            # --- e. negative control: the bot watches a room it is never
            # --- invited to while its two members build it and talk inside.
            # --- Fresh browsers: one facade Device belongs to exactly one MLS
            # --- group, so a-1/b-1 cannot enter a second room (the same reason
            # --- the relay smoke uses fresh devices for its second room).
            c1, d1 = Browser('c-1', relay), Browser('d-1', relay)
            for dev_obj, actor in [(c1, 'c'), (d1, 'd')]:
                policy.mutate(['-enroll-first', '-input', str(policy.evidence_file(
                    {'device_id': dev_obj.dev, 'actor': actor, 'subject': f'person-{actor}',
                     'signing_key': dev_obj.key_hex}))], policy.revision)
            d1.publish_key_package(PRIVATE)
            c1.call('create')
            c1.joined[PRIVATE] = True
            c1.add(d1, PRIVATE, ['c-1', 'd-1'])
            c1.post_ok('application', c1.call('encrypt', bound(c1.dev, list(b'private hello'), room=PRIVATE)),
                       c1.client_id('p1'), PRIVATE)
            private_view = relay.http('GET', f'/v2/rooms/{PRIVATE}/events?device=c-1&after=0')
            assert private_view[0] == 200 and private_view[1]['events'], private_view
            last_private = max(ev['seq'] for ev in private_view[1]['events'])
            # Tripwire (review 2 L: the control used to pass vacuously): the
            # bot must prove it READ the private room up to the message —
            # a stale pre-creation status, a misspelled watch room or a
            # swallowed 404 all leave the cursor behind and fail here.
            bot.wait_for(lambda line: line.get('event') == 'status' and any(
                r['room'] == PRIVATE and r['cursor'] >= last_private for r in line['rooms']), timeout=30)
            assert all(ev['device'] != 'bot-1' for ev in private_view[1]['events']), 'bot must never POST to the private room'
            watch = bot.latest_status(PRIVATE)
            assert watch['joined'] is False and watch['echoes'] == 0, watch
            with bot.lock:
                private_lines = [line for line in bot.lines if line.get('room') == PRIVATE
                                 and line.get('event') in ('joined', 'application', 'echo', 'welcome_ignored',
                                                           'undecryptable', 'rejected', 'echo_conflict')]
            assert not private_lines, private_lines
            # Positive control: a real member decrypts what the bot could only watch.
            assert d1.sync(PRIVATE) == [b'private hello']
            main_room = bot.latest_status(ROOM)
            assert main_room['joined'] is True and main_room['echoes'] == 3, main_room
            receipt['checks']['uninvited_room_no_join_no_decrypt_no_posts'] = True

            # --- #755 (bot step): this relay has GET /v2/watch, so the bot
            # --- waits on it between rounds instead of reading both rooms
            # --- every 200 ms. It says so once (`relay_watch`, mode watch),
            # --- never fell back to polling on this healthy relay, and its
            # --- status lines carry the mode. Everything above (join, echoes,
            # --- the private room's cursor) was therefore driven by the watch.
            watching = bot.wait_for(lambda line: line.get('event') == 'relay_watch' and line.get('mode') == 'watch', timeout=30)
            assert watching['wait_ms'] == 12000, watching
            with bot.lock:
                fallbacks = [line for line in bot.lines if line.get('event') == 'relay_watch' and line.get('mode') != 'watch']
                last_status = [line for line in bot.lines if line.get('event') == 'status'][-1]
            assert not fallbacks, fallbacks
            assert last_status.get('relay_watch') == 'watch', last_status
            receipt['checks']['bot_waits_on_relay_watch'] = True

            lines = bot.assert_clean()
            bot.stop()
            receipt['bot_events'] = len(lines)
            receipt['checks']['bot_session_clean_exit'] = True

            # --- f. caller auth required (review C1) on a second relay with a
            # --- fresh topology (e-1 + bot-2, own policy chain and data dir):
            # --- a facade Device belongs to exactly one MLS group, so the
            # --- section-e devices cannot enter another room. The test issuer
            # --- is one ES256 key behind a JWKS file (60 s leeway on the relay
            # --- side makes naturally-short token lifetimes impractical to
            # --- await, so rotation is exercised with a born-expired token).
            issuer = TestIssuer()
            jwks_path = evidence / 'auth-jwks.json'
            jwks_path.write_text(issuer.jwks())
            token_file = evidence / 'bot-2-access.jwt'
            policy_auth_state = evidence / 'device-policy-auth'
            policy_auth_state.mkdir(mode=0o700)
            policy_auth = Policy(args.devices_binary.resolve(), policy_auth_state, evidence)
            view = policy_auth.run(['-init'])
            assert view['revision'] == 1 and view['devices'] == [], view
            policy_auth.revision = 1
            relay_auth = Relay(args.relay_binary.resolve(), evidence / 'relay-data-auth', evidence,
                               policy_auth_state, required_jwks=jwks_path, log_name='relay-auth.log')
            bot_auth = None
            try:
                relay_auth.start()

                # --- no token and a garbage token are a bare 401 carrying
                # --- WWW-Authenticate; the health probe above already proved
                # --- /v2/health stays open.
                status, body = relay_auth.http('POST', f'/v2/rooms/{AUTH_ROOM}/keypackages',
                                               {'device': 'e-1', 'packages': []})
                assert status == 401 and body['error'] == 'unauthorized', (status, body)
                www = {k.lower(): v for k, v in relay_auth.last_headers.items()}.get('www-authenticate', '')
                assert www.startswith('Bearer '), relay_auth.last_headers
                status, body = relay_auth.http('POST', f'/v2/rooms/{AUTH_ROOM}/keypackages',
                                               {'device': 'e-1', 'packages': []},
                                               headers={'Cf-Access-Jwt-Assertion': 'not-a-jwt'})
                assert status == 401 and body['error'] == 'unauthorized', (status, body)

                e1 = Browser('e-1', relay_auth)
                e1.auth_headers = {'Authorization': f'Bearer {issuer.mint("person-e")}'}
                policy_auth.mutate(['-enroll-first', '-input', str(policy_auth.evidence_file(
                    {'device_id': 'e-1', 'actor': 'e', 'subject': 'person-e',
                     'signing_key': e1.key_hex}))], policy_auth.revision)
                # A valid token whose sub is not the device's policy subject is
                # the same opaque 403 as an unknown device (reason not shown).
                status, body = relay_auth.http(
                    'POST', f'/v2/rooms/{AUTH_ROOM}/keypackages',
                    {'device': 'e-1', 'packages': [{'ref': 'probe', 'bytes': b64(b'junk')}]},
                    headers={'Authorization': f'Bearer {issuer.mint("person-evil")}'})
                assert status == 403 and body['error'] == 'device_subject_mismatch', (status, body)
                receipt['checks']['required_mode_bare_401_and_opaque_403'] = True

                # --- the bot reads its assertion from a file: it publishes
                # --- before its device is enrolled, so under required mode its
                # --- first attempts land as the opaque 403 and must be retried
                # --- (not fatal) until the identity-line enrollment below.
                token_file.write_text(issuer.mint('person-bot', lifetime=600))
                state_file = evidence / 'bot-2-state.json'
                bot_auth = Bot(args.bot_binary, relay_auth, AUTH_ROOM, 'bot-2', jwt_file=token_file,
                               state_file=state_file)
                identity2 = bot_auth.wait_for(lambda line: line.get('event') == 'identity')
                assert identity2['room'] == AUTH_ROOM and identity2['watch_room'] is None, identity2
                policy_auth.mutate(['-enroll-first', '-input', str(policy_auth.evidence_file(
                    {'device_id': 'bot-2', 'actor': 'bot', 'subject': 'person-bot',
                     'signing_key': identity2['public_key']}))], policy_auth.revision)
                ready2 = bot_auth.wait_for(lambda line: line.get('event') == 'ready')
                assert ready2['key_ref'], ready2
                receipt['checks']['bot_publishes_from_token_file_before_enrollment'] = True

                # --- the exact invite flow of the main room, now under caller
                # --- auth: e-1 consumes bot-2's package, commits the add (the
                # --- actor roster seeds with 'bot'), sends the targeted
                # --- Welcome, and the bot joins and echoes.
                e1.call('create')
                e1.joined[AUTH_ROOM] = True
                status, kp_bot2 = relay_auth.http(
                    'GET', f'/v2/rooms/{AUTH_ROOM}/keypackages?device=bot-2&consumer=e-1',
                    headers=e1.auth_headers)
                assert status == 200 and kp_bot2['bytes'], (status, kp_bot2)
                framed = bytes(e1.call('invite_with_commit', list(base64.b64decode(kp_bot2['bytes']))))
                size = int.from_bytes(framed[:4], 'little')
                commit, welcome = framed[4:4 + size], framed[4 + size:]
                e1.joined[AUTH_ROOM] = 'pending'
                e1.post_ok('commit', list(commit), 'add-bot2', AUTH_ROOM, members=member_wire(['e-1', 'bot-2']))
                e1.sync(AUTH_ROOM)
                assert e1.joined[AUTH_ROOM] is True, 'own commit echo not reached'
                e1.post_ok('welcome', list(welcome), 'welcome-bot2', AUTH_ROOM, targets=['bot-2'])
                joined2 = bot_auth.wait_for(lambda line: line.get('event') == 'joined' and line.get('room') == AUTH_ROOM)
                assert joined2['epoch'] == 1, joined2
                text_e = 'auth echo'.encode()
                e1.post_ok('application', e1.call('encrypt', bound(e1.dev, list(text_e), room=AUTH_ROOM)),
                           e1.client_id('t1'), AUTH_ROOM)
                bot_auth.wait_echo(len(text_e))
                seen_e1 = e1.sync(AUTH_ROOM)
                assert seen_e1 == [text_e], seen_e1
                receipt['checks']['token_file_bot_joins_and_echoes_under_required_mode'] = True

                # --- rotation: the file flips to a born-expired assertion, the
                # --- bot's next request must 401 (it is really re-reading the
                # --- file, not caching) — announced once as auth_wait, then it
                # --- keeps polling instead of dying. A fresh token in the same
                # --- file recovers the session without a restart.
                token_file.write_text(issuer.mint('person-bot', lifetime=-70))
                bot_auth.wait_for(lambda line: line.get('event') == 'auth_wait', timeout=20)
                token_file.write_text(issuer.mint('person-bot', lifetime=600))
                text_e2 = 'recovered'.encode()
                e1.post_ok('application', e1.call('encrypt', bound(e1.dev, list(text_e2), room=AUTH_ROOM)),
                           e1.client_id('t2'), AUTH_ROOM)
                bot_auth.wait_echo(len(text_e2), timeout=30)
                lines2 = bot_auth.assert_clean()
                auth_waits = [line for line in lines2 if line.get('event') == 'auth_wait']
                assert len(auth_waits) == 1, auth_waits
                receipt['checks']['expired_token_auth_wait_then_file_rotation_recovery'] = True

                # --- ack (review 2 B-H4): the bot acknowledges what it has
                # --- persisted, so the relay's pruning cursor for bot-2 moves
                # --- (before #231 the bot never acked and pinned the room).
                bot_headers = {'Authorization': f'Bearer {issuer.mint("person-bot")}'}
                deadline = time.monotonic() + 5
                while True:
                    status, view = relay_auth.http('GET', f'/v2/rooms/{AUTH_ROOM}/events?device=bot-2&after=0',
                                                   headers=bot_headers)
                    assert status == 200, (status, view)
                    if view['cursor'] > 0:
                        break
                    assert time.monotonic() < deadline, f'bot never acked: cursor stayed 0: {view}'
                    time.sleep(0.2)
                receipt['checks']['bot_acks_persisted_cursor'] = {'cursor': view['cursor']}

                # --- poison (review 2 B-H1/B-H3): a garbage application from a
                # --- member and a stray Welcome targeted at the already-joined
                # --- bot are reported and skipped — the bot keeps its identity
                # --- (no facade retirement, no dead state on disk) and echoes
                # --- the next real message. Before #231 one undecryptable event
                # --- retired the device for good and a second Welcome was fatal.
                e1.post_ok('application', list(os.urandom(96)), e1.client_id('poison-app'), AUTH_ROOM)
                bot_auth.wait_for(lambda line: line.get('event') == 'undecryptable', timeout=20)
                e1.post_ok('welcome', list(os.urandom(64)), e1.client_id('stray-welcome'), AUTH_ROOM,
                           targets=['bot-2'])
                bot_auth.wait_for(lambda line: line.get('event') == 'welcome_ignored', timeout=20)
                text_e3 = 'after poison'.encode()
                e1.post_ok('application', e1.call('encrypt', bound(e1.dev, list(text_e3), room=AUTH_ROOM)),
                           e1.client_id('t2b'), AUTH_ROOM)
                bot_auth.wait_echo(len(text_e3), timeout=30)
                seen_e3 = e1.sync(AUTH_ROOM)
                assert seen_e3 == [text_e2, text_e3], seen_e3
                lines2 = bot_auth.assert_clean(allow={'undecryptable'})
                assert sum(line.get('event') == 'undecryptable' for line in lines2) == 1, lines2
                assert sum(line.get('event') == 'welcome_ignored' for line in lines2) == 1, lines2
                assert not any(line.get('event') == 'joined' and line['seq'] > joined2['seq'] for line in lines2)
                receipt['checks']['poison_application_and_stray_welcome_reported_not_fatal'] = True

                # --- h. commit after the bot joined (review 2 CI-M8): e-1
                # --- invites a third device in a second commit. The room's
                # --- actor roster seeds from the first commit ('e', 'bot'), so
                # --- a brand-new actor in the members list would be refused at
                # --- POST (tracked rooms gain actors only by seeding or
                # --- policy, not by declaration): the added device is e-2, a
                # --- second device of the EXISTING actor, enrolled through the
                # --- E2 gate — e-1 signs approve-device evidence (the same
                # --- canonical bytes the trusted-device screen produces) and
                # --- the owner CLI verifies it before the add. The bot is a
                # --- member now, so it must APPLY the epoch advance (no
                # --- rejected/undecryptable, no retirement) and keep echoing
                # --- through the ratchet move; the new member decrypts from
                # --- its Welcome onward.
                e2 = Browser('e-2', relay_auth)
                e2.auth_headers = {'Authorization': f'Bearer {issuer.mint("person-e")}'}
                ev = e1.call('sign_approval',
                             {'action': 'approve-device', 'device_id': 'e-2', 'actor': 'e',
                              'subject': 'person-e', 'signing_key': e2.key_hex,
                              'acceptance': 'trusted-device-fingerprint',
                              'base_revision': policy_auth.revision})
                canonical_len = int.from_bytes(ev[:4], 'little')
                policy_auth.mutate(['-add-device', '-input', str(policy_auth.evidence_file(
                    {'device_id': 'e-2', 'actor': 'e', 'subject': 'person-e',
                     'signing_key': e2.key_hex, 'base_revision': policy_auth.revision,
                     'signature': bytes(ev[4 + canonical_len:]).hex()}))], policy_auth.revision)
                e2.publish_key_package(AUTH_ROOM)
                e1.add(e2, AUTH_ROOM, ['e-1', 'bot-2', 'e-2'])
                text_h = 'after second commit'.encode()
                e1.post_ok('application', e1.call('encrypt', bound(e1.dev, list(text_h), room=AUTH_ROOM)),
                           e1.client_id('t4'), AUTH_ROOM)
                bot_auth.wait_echo(len(text_h), timeout=30)
                assert e1.sync(AUTH_ROOM) == [text_h], 'e-1 sees the bot echo through the ratchet move'
                assert e2.sync(AUTH_ROOM) == [text_h, text_h], 'new member decrypts the message and the bot echo'
                bot_auth.assert_clean(allow={'undecryptable'})
                receipt['checks']['commit_after_join_followed'] = True

                # --- i. poison commit (review 2 CI-M8, B-H1): a member's
                # --- garbage commit is refused by the facade, rolled back,
                # --- reported once and skipped — the bot keeps its ratchet
                # --- and echoes the next application.
                e1.post_ok('commit', list(os.urandom(128)), e1.client_id('poison-commit'), AUTH_ROOM,
                           members=member_wire(['e-1', 'bot-2', 'e-2']))
                bot_auth.wait_for(lambda line: line.get('event') == 'rejected' and line.get('kind') == 'commit',
                                  timeout=20)
                text_i = 'after poison commit'.encode()
                e1.post_ok('application', e1.call('encrypt', bound(e1.dev, list(text_i), room=AUTH_ROOM)),
                           e1.client_id('t5'), AUTH_ROOM)
                bot_auth.wait_echo(len(text_i), timeout=30)
                assert e1.sync(AUTH_ROOM) == [text_i], 'e-1 sees the bot echo after the refused commit'
                lines_i = bot_auth.assert_clean(allow={'undecryptable', 'rejected'})
                assert sum(line.get('event') == 'rejected' for line in lines_i) == 1, lines_i
                receipt['checks']['poison_commit_reported_not_fatal'] = True

                # --- g. persistent identity restart: the whole session above
                # --- ran with --state-file (fresh identity snapshotted before
                # --- its first POST; join, commits and every echo flushed per
                # --- poll round). Stop the bot and start it again on the same
                # --- file: it must come back as the SAME identity (same
                # --- public key → the enrollment still matches), at the SAME
                # --- cursor (no replay, no second Welcome) and keep echoing
                # --- on the ratchet it never re-derived — no re-invite, no
                # --- re-enrollment.
                # (the session-wide scan still sees i's provoked `rejected`)
                bot_auth.assert_clean(allow={'undecryptable', 'rejected'})
                # (CI-M8) No sleep here: the bot persists an echo's state
                # BEFORE the POST leaves (B-H2) and flushes a dirty round at
                # round end, so the observed echo above already implies the
                # state file is current. The restored-identity assertion
                # below is the tripwire for that ordering; the old
                # time.sleep(1) only hid a persist race.
                bot_auth.stop()
                bot_auth = Bot(args.bot_binary, relay_auth, AUTH_ROOM, 'bot-2',
                               jwt_file=token_file, state_file=state_file)
                identity3 = bot_auth.wait_for(lambda line: line.get('event') == 'identity')
                assert identity3['restored'] is True, identity3
                assert identity3['public_key'] == identity2['public_key'], identity3
                ready3 = bot_auth.wait_for(lambda line: line.get('event') == 'ready')
                assert ready3['public_key'] == identity2['public_key'], ready3
                # Nothing is pending for e-1 (every echo was drained above);
                # then traffic that only exists after the restart: the resumed
                # bot must decrypt and echo it.
                drained = e1.sync(AUTH_ROOM)
                assert drained == [], drained
                text_g = 'after restart'.encode()
                e1.post_ok('application', e1.call('encrypt', bound(e1.dev, list(text_g), room=AUTH_ROOM)),
                           e1.client_id('t3'), AUTH_ROOM)
                bot_auth.wait_echo(len(text_g), timeout=30)
                seen_g = e1.sync(AUTH_ROOM)
                assert seen_g == [text_g], seen_g
                lines3 = bot_auth.assert_clean()
                # Resumed, not re-joined: no Welcome processing on restart.
                assert not any(line.get('event') == 'joined' for line in lines3), lines3
                receipt['checks']['restarted_bot_resumes_identity_cursor_and_echo'] = True
                receipt['state'] = {'file': state_file.name, 'restored_identity': True,
                                    'reinvite_needed': False}
                bot_auth.stop()
                receipt['bot_resume_events'] = len(lines3)
                receipt['checks']['bot_resume_session_clean_exit'] = True

                # --- j. POST-then-SIGKILL (review 2 CI-M8): resume, echo,
                # --- kill -9 the instant an echo is on the wire, resume
                # --- again. The state file was flushed before the POST
                # --- (B-H2), so the second resume must come back as the same
                # --- identity, never re-derive a sent echo (no
                # --- client_id_reuse) and answer the next message.
                bot_auth = Bot(args.bot_binary, relay_auth, AUTH_ROOM, 'bot-2', jwt_file=token_file,
                               state_file=state_file)
                identity4 = bot_auth.wait_for(lambda line: line.get('event') == 'identity')
                assert identity4['restored'] is True and identity4['public_key'] == identity2['public_key'], identity4
                bot_auth.wait_for(lambda line: line.get('event') == 'ready')
                text_j = 'before sigkill'.encode()
                e1.post_ok('application', e1.call('encrypt', bound(e1.dev, list(text_j), room=AUTH_ROOM)),
                           e1.client_id('t6'), AUTH_ROOM)
                bot_auth.wait_echo(len(text_j), timeout=30)
                bot_auth.kill()
                bot_auth = Bot(args.bot_binary, relay_auth, AUTH_ROOM, 'bot-2', jwt_file=token_file,
                               state_file=state_file)
                identity5 = bot_auth.wait_for(lambda line: line.get('event') == 'identity')
                assert identity5['restored'] is True and identity5['public_key'] == identity2['public_key'], identity5
                bot_auth.wait_for(lambda line: line.get('event') == 'ready')
                text_j2 = 'after sigkill'.encode()
                e1.post_ok('application', e1.call('encrypt', bound(e1.dev, list(text_j2), room=AUTH_ROOM)),
                           e1.client_id('t7'), AUTH_ROOM)
                bot_auth.wait_echo(len(text_j2), timeout=30)
                seen_j = e1.sync(AUTH_ROOM)
                assert seen_j == [text_j, text_j2], seen_j
                lines_j = bot_auth.assert_clean()
                receipt['checks']['post_then_sigkill_resume_without_reuse'] = True
                receipt['bot_sigkill_events'] = len(lines_j)

                receipt['auth'] = {'issuer': ISSUER, 'audience': AUDIENCE, 'kid': issuer.kid,
                                   'jwks': jwks_path.name, 'bot_token': '--access-jwt-file (re-read per request)',
                                   'bot_state_file': state_file.name}
                receipt['bot_auth_events'] = len(lines2)
                receipt['checks']['bot_auth_session_clean_exit'] = True
            finally:
                if bot_auth is not None and bot_auth.proc.poll() is None:
                    bot_auth.stop()
                relay_auth.stop()
    finally:
        relay.stop()
        server.shutdown()

    out = evidence / 'verification.json'
    out.write_text(json.dumps(receipt, indent=2, ensure_ascii=False) + '\n')
    print(out, flush=True)
    print(json.dumps(receipt['attachment'], indent=2), flush=True)


if __name__ == '__main__':
    main()
