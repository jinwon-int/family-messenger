"""The Native MLS workflows must stay in step with each other.

`native-mls-cache.yml` fills on main the caches that `native-mls.yml` reads, and the
required check `native-mls` is a gate over the two heavy jobs. A drifted pin would leave
the cache silently unused; a job missing from the gate would leave it silently unchecked.
Text checks on purpose: no YAML dependency.
"""
import re
import unittest
from pathlib import Path

WORKFLOWS = Path(__file__).resolve().parents[1] / '.github' / 'workflows'
MAIN = (WORKFLOWS / 'native-mls.yml').read_text()
CACHE = (WORKFLOWS / 'native-mls-cache.yml').read_text()


def pin(text, name):
    found = re.findall(rf'^  {name}: (\S+)$', text, re.M)
    assert len(found) == 1, (name, found)
    return found[0]


def job(text, name):
    match = re.search(rf'^  {re.escape(name)}:\n(.*?)(?=^  [a-z][\w-]*:\n|\Z)', text, re.M | re.S)
    assert match, name
    return match.group(1)


def go_cache_inputs(text):
    return {re.sub(r'\s+', ' ', m) for m in re.findall(r'cache-dependency-path: \|\n((?: +\S+go\.sum\n)+)', text)}


class NativeMlsWorkflows(unittest.TestCase):
    def test_cache_fill_uses_the_same_pins(self):
        for name in ('RUST_TOOLCHAIN', 'WASM_BINDGEN_VERSION', 'WASM_BINDGEN_SHA256'):
            self.assertEqual(pin(MAIN, name), pin(CACHE, name), name)

    def test_go_cache_key_inputs_match(self):
        self.assertEqual(len(go_cache_inputs(MAIN)), 1)
        self.assertEqual(go_cache_inputs(MAIN), go_cache_inputs(CACHE))

    def test_cargo_cache_goes_through_the_shared_action(self):
        for text in (MAIN, CACHE):
            for track in ('browser', 'bot'):
                self.assertRegex(text, rf'native-mls-cargo-cache\n        with:\n          track: {track}\n')
            self.assertNotRegex(text, r'uses: actions/cache(/restore)?@\S+\n(?:.*\n){1,6}?.*\.cargo')

    def test_gate_covers_every_heavy_job_and_always_runs(self):
        gate = job(MAIN, 'native-mls')
        self.assertIn('if: always()', gate)
        self.assertIn('needs: [native-mls-browser, native-mls-relay]', gate)
        for variable, name in (('BROWSER', 'native-mls-browser'), ('RELAY', 'native-mls-relay')):
            self.assertIn(f'{variable}: ${{{{ needs.{name}.result }}}}', gate)
            self.assertIn(f'[ "${variable}" = success ]', gate)
            job(MAIN, name)

    def test_heavy_jobs_share_one_scope_rule(self):
        self.assertIn('pattern: &native-scope ', job(MAIN, 'native-mls-browser'))
        self.assertIn('pattern: *native-scope\n', job(MAIN, 'native-mls-relay'))


if __name__ == '__main__':
    unittest.main()
