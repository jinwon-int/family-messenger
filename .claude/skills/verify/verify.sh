#!/usr/bin/env bash
# See the hande web change work: build, test, open in two real browsers, take screenshots.
#
#   .claude/skills/verify/verify.sh unit              node unit tests only (seconds)
#   .claude/skills/verify/verify.sh web [try.py]      unit tests + smoke + screenshots; try.py = your own steps
#   .claude/skills/verify/verify.sh shots [try.py]    screenshots only, for the edit → look loop
#
# Needs docker, node 22 and python3 with venv. No Rust or Go on the host.
# Loopback and synthetic data only. Everything is written under artifacts/verify/ (gitignored)
# and two docker volumes (family-messenger-verify-*). Builds are reused while their inputs are unchanged.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(git -C "$here" rev-parse --show-toplevel)"
cd "$repo"
work="$repo/artifacts/verify"
mkdir -p "$work"
mls=archive/experiments/openmls-browser
relay=archive/native-mls/server
jobs=$(( ($(nproc) + 1) / 2 ))   # leave half of the machine to whatever else runs on it

say() { printf '\n== %s\n' "$*"; }

inputs() { # inputs <pathspec>… → one hash over names and contents, uncommitted edits included
  git ls-files -z -co --exclude-standard -- "$@" | LC_ALL=C sort -zu \
    | while IFS= read -r -d '' f; do [ -f "$f" ] && sha256sum "$f"; done | sha256sum | cut -c1-16
}

unit() {
  node --test archive/native-mls/web/hande/tests/*.test.mjs "$mls"/web/*.test.mjs > "$work/unit.log" 2>&1 \
    || { grep -E '^not ok|^# (pass|fail)|✖' "$work/unit.log" | head -40; echo "unit tests FAILED — $work/unit.log"; return 1; }
  echo "unit tests: $(grep -E '^(#|ℹ) pass' "$work/unit.log")"
}

build_bundle() {
  local key out="$work/mls-pkg"
  key="$(inputs "$mls" ":!$mls/web" ":!$mls/*.md" "$here/Dockerfile")"
  if [ "$(cat "$out.key" 2>/dev/null)" = "$key" ]; then echo "bundle: unchanged, reused"; return; fi
  echo "bundle: building (a few minutes the first time) — $work/bundle.log"
  rm -rf "$out" "$out.key"; mkdir -p "$out"
  {
    docker build -t family-messenger/verify-wasm:local "$here"
    # Built from a copy, so node_modules/ and target/ never appear in the checkout.
    docker run --rm -v "$repo:/src:ro" -v "$out:/out" -v family-messenger-verify-cargo:/cache \
      -e CARGO_BUILD_JOBS="$jobs" -e CARGO_TARGET_DIR=/cache/target -e OWNER="$(id -u):$(id -g)" \
      -e MLS_WASM_BINDGEN=/usr/local/bin/wasm-bindgen -e npm_config_cache=/cache/npm \
      family-messenger/verify-wasm:local bash -euo pipefail -c '
        mkdir -p /repo/archive/experiments/openmls-browser
        cd /repo/archive/experiments/openmls-browser
        tar -C /src/archive/experiments/openmls-browser --exclude=./target --exclude=./node_modules --exclude=./pkg -cf - . | tar xf -
        mkdir -p /cache/registry; ln -sfn /cache/registry /usr/local/cargo/registry
        npm ci --ignore-scripts --no-audit --no-fund
        ./build.sh /tmp/pkg
        cp /tmp/pkg/* /out/; chown -R "$OWNER" /out'
  } > "$work/bundle.log" 2>&1 || { tail -30 "$work/bundle.log"; echo "bundle build FAILED"; return 1; }
  if cmp -s "$out/bundle-sha256.txt" "$mls/bundle-sha256.txt"; then
    echo "bundle: built, identical to the committed manifest"
  else
    echo "bundle: built, DIFFERS from $mls/bundle-sha256.txt — expected only when you changed the Rust or custody source; then commit the new manifest"
  fi
  echo "$key" > "$out.key"
}

build_relay() {
  local key out="$work/native-mls-relay"
  key="$(inputs "$relay" ":!$relay/*.md" deploy/native-relay/build/Dockerfile)"
  if [ "$(cat "$out.key" 2>/dev/null)" = "$key" ]; then echo "relay: unchanged, reused"; return; fi
  echo "relay: building — $work/relay-build.log"
  rm -f "$out" "$out.key"
  {
    docker build -t family-messenger/native-relay-build:local deploy/native-relay/build
    docker run --rm -v "$repo:/src:ro" -v "$work:/out" -v family-messenger-verify-go:/cache \
      -e GOCACHE=/cache/build -e GOMODCACHE=/cache/mod -e GOMAXPROCS="$jobs" -e OWNER="$(id -u):$(id -g)" \
      -w "/src/$relay" family-messenger/native-relay-build:local \
      bash -euc 'go build -trimpath -buildvcs=false -o /out/native-mls-relay . && chown "$OWNER" /out/native-mls-relay'
  } > "$work/relay-build.log" 2>&1 || { tail -30 "$work/relay-build.log"; echo "relay build FAILED"; return 1; }
  echo "relay: built"
  echo "$key" > "$out.key"
}

browser() {
  local key; key="$(inputs requirements-native-test.txt)"
  if [ "$(cat "$work/venv.key" 2>/dev/null)" = "$key" ]; then return; fi
  {
    python3 -m venv "$work/venv"
    "$work/venv/bin/pip" install --quiet -r requirements-native-test.txt
    "$work/venv/bin/playwright" install chromium
  } > "$work/browser.log" 2>&1 || { tail -20 "$work/browser.log"; echo "browser setup FAILED"; return 1; }
  echo "$key" > "$work/venv.key"
  echo "browser: ready"
}

smoke() {
  "$work/venv/bin/python" archive/native-mls/tests/native_hande_web_smoke.py \
    --bundle "$work/mls-pkg" --relay-binary "$work/native-mls-relay" > "$work/smoke.log" 2>&1 \
    || { tail -40 "$work/smoke.log"; echo "smoke FAILED — $work/smoke.log"; return 1; }
  echo "smoke: passed — $work/smoke.log"
}

shots() {
  "$work/venv/bin/python" "$here/screens.py" --bundle "$work/mls-pkg" --relay-binary "$work/native-mls-relay" \
    --out "$work/shots" ${1:+--try "$1"}
}

together() { # run every named step at the same time; fail if any failed
  local pids=() rc=0 step
  for step in "$@"; do $step & pids+=("$!"); done
  for step in "${pids[@]}"; do wait "$step" || rc=1; done
  return "$rc"
}

case "${1:-}" in
  unit) unit ;;
  web)
    say "tests and builds"; together unit build_bundle build_relay browser
    say "real browsers"; together smoke "shots ${2:-}" ;;
  shots)
    say "builds"; together build_bundle build_relay browser
    say "screens"; shots "${2:-}" ;;
  *) sed -n '2,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
