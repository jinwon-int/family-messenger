---
name: verify
description: Use after changing the hande web app (archive/native-mls/web/hande), the shared web modules, the relay or the MLS facade, before saying the change works or opening a PR. Builds everything, runs the tests, opens the app as two people in a real browser and saves screenshots to look at.
---

# Verify a hande web change

Tests passing is not the finish line. The finish line is: **you used the changed thing in a
running app and looked at the result.**

## Do this

1. Write the steps that reach your change, in a scratch file outside the repo:

   ```python
   # /tmp/try.py — owner and mom are Playwright pages with the same two-person room open.
   def run(owner, mom, shot):
       owner.click('[data-testid="open-menu"]')
       shot(owner, 'menu-open')          # → artifacts/verify/shots/menu-open.png
   ```

   Find elements by `data-testid` in `web/hande/*.js`; the longer flows are in
   `archive/native-mls/tests/native_hande_web_smoke.py`. For a bug fix, make the steps
   reproduce the bug, and run them once on the old code to see them fail.

2. `.claude/skills/verify/verify.sh shots /tmp/try.py` while you iterate.

3. **Open every PNG it lists with the Read tool.** The four standard ones show a room on a PC
   and at phone width, in the night and day themes. Look for: text cut off or overlapping,
   something outside its box, unreadable contrast, an empty area, wrong Korean copy.

4. `.claude/skills/verify/verify.sh web /tmp/try.py` once at the end: unit tests, the
   two-browser smoke CI also runs, and your steps.

5. Report what you saw, not only that it passed. Say what you could not check here.

| You changed | Run |
|---|---|
| Web screens or modules | `shots` while working, `web` at the end |
| Pure logic with a `*.test.mjs` | `unit` while working, `web` at the end |
| Relay (`server/`) | `web`, plus `go test ./...` in `archive/native-mls/server` |
| Rust facade or `custody/` | `web`; if the bundle differs from the committed manifest, commit the new one |

## Good to know

- Needs docker, Node 22 and python3 with venv. Not Rust or Go. If docker is missing, run `unit`
  and say that the screens were not checked.
- The first build takes several minutes: run it in the background. Later runs reuse whatever did not change.
- `steps FAILED` still saves `failed-owner.png` and `failed-mom.png`. Look at them first.
- `page error` means the page threw an exception. Never report success over it.
- To compare with `main`, run the same `try.py` in a worktree of `main`.
- Synthetic data on loopback only. Never point this at the running service, and do not attach a
  screenshot of a real conversation to an issue or PR.
- iOS and Android are not covered: those screens are checked by their CI workflows and on devices.
- Free the space with `rm -rf artifacts/verify` and
  `docker volume rm family-messenger-verify-cargo family-messenger-verify-go`.
