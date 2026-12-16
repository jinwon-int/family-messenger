#!/usr/bin/env bash
# #1094 기록 봇 레인 — CF Access 서비스 토큰으로 730h JWT 를 받아 기록 봇이 읽는 파일에 둔다.
# install-node-bot.sh 가 노드 봇에 만드는 jwt-refresh.sh 와 같은 절차이고, 경로·사용자만 기록 봇용이다.
# 차이 하나: 토큰 값은 명령줄이 아니라 0600 헤더 파일(curl -H @file)로 넘겨 프로세스 목록에 보이지 않게 한다.
# 값은 이 호스트 밖으로 나가지 않고 출력되지 않는다(토큰 env root 0600, JWT·common_name hande-archive 0600).
set -euo pipefail
umask 077
: "${ARCHIVE_TOKEN_ENV:?ARCHIVE_TOKEN_ENV unset}" "${ARCHIVE_RELAY_PUBLIC_URL:?ARCHIVE_RELAY_PUBLIC_URL unset}"
user="${ARCHIVE_BOT_USER:-hande-archive}"
out_dir="${ARCHIVE_BOT_STATE:-/var/lib/hande-archive-bot}/bot"
if [ ! -f "$ARCHIVE_TOKEN_ENV" ] || [ -L "$ARCHIVE_TOKEN_ENV" ]; then
  echo "jwt-refresh: token env missing or a symlink" >&2; exit 1
fi
set -a
# shellcheck disable=SC1090  # 토큰 env 경로는 설정값(ARCHIVE_TOKEN_ENV)
. "$ARCHIVE_TOKEN_ENV"
set +a
: "${CF_ACCESS_CLIENT_ID:?token env lacks CF_ACCESS_CLIENT_ID}" "${CF_ACCESS_CLIENT_SECRET:?token env lacks CF_ACCESS_CLIENT_SECRET}"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
printf 'CF-Access-Client-Id: %s\nCF-Access-Client-Secret: %s\n' "$CF_ACCESS_CLIENT_ID" "$CF_ACCESS_CLIENT_SECRET" > "$work/h"
unset CF_ACCESS_CLIENT_ID CF_ACCESS_CLIENT_SECRET
hdr="$(curl -s -o /dev/null -D - --max-time 25 -H @"$work/h" "$ARCHIVE_RELAY_PUBLIC_URL/v2/health")"
jwt="$(printf '%s' "$hdr" | grep -i '^set-cookie: CF_Authorization=' | sed -E 's/^[^=]*=([^;]*).*/\1/' | tr -d '\r' | head -1)"
if [ -z "$jwt" ]; then
  echo "jwt-refresh: no CF_Authorization cookie (status $(printf '%s' "$hdr" | head -1 | tr -d '\r'))" >&2; exit 1
fi
cn="$(python3 - "$jwt" <<'PY'
import sys, json, base64
p = sys.argv[1].split(".")[1]; p += "=" * (-len(p) % 4)
print(json.loads(base64.urlsafe_b64decode(p))["common_name"])
PY
)"
for name in jwt common_name; do
  if [ "$name" = jwt ]; then printf '%s' "$jwt" > "$out_dir/.$name.tmp"; else printf '%s' "$cn" > "$out_dir/.$name.tmp"; fi
  chown "$user:$user" "$out_dir/.$name.tmp"; chmod 600 "$out_dir/.$name.tmp"; mv -f "$out_dir/.$name.tmp" "$out_dir/$name"
done
echo "jwt-refresh: ok ($(wc -c < "$out_dir/jwt") B, 730h)"
