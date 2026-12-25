# WASM bundle toolchain for verify.sh. The versions are the pins build.sh and native-mls.yml
# enforce; build.sh fails closed on any mismatch and verify.sh compares the bundle with the
# committed hash manifest, so a stale pin here cannot pass unnoticed.
FROM node:22-bookworm-slim@sha256:c88745c2d38bc82ba20d2bdfdb18423b1d2b8968dbcfc6dbae140044ed14b31e AS node
FROM rust:1.94.1-slim-bookworm@sha256:cf9dd0ec73e75f827fe59123fff9dc65af1a1c8363c3c31ee8d7f8ad0b6a5fb2
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
RUN set -eu; ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm; \
    rustup target add wasm32-unknown-unknown; \
    apt-get update -qq; apt-get install -qq -y --no-install-recommends curl ca-certificates >/dev/null; \
    v=0.2.126; d="wasm-bindgen-$v-x86_64-unknown-linux-musl"; \
    curl -sSfL -o /tmp/wb.tgz "https://github.com/wasm-bindgen/wasm-bindgen/releases/download/$v/$d.tar.gz"; \
    echo "064948d58e2d6c0a745216477a639ba696216d6309aaa902939d1b865b1d869d  /tmp/wb.tgz" | sha256sum -c -; \
    tar xzf /tmp/wb.tgz -C /tmp; install -m 0755 "/tmp/$d/wasm-bindgen" /usr/local/bin/; rm -rf /tmp/wb.tgz "/tmp/$d"
