#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

# Link the CLI against the real native library with a non-listening server stub.
cat >"$scratch/server.c" <<'C'
#include "dray_internal.h"
#include <stdio.h>

bool dray_server_start(int port) {
    fprintf(stderr, "server called for port %d\n", port);
    return false;
}
C
"${CC:-cc}" -I"$root/src/c/include" "$root/src/c/src/dray_cli.c" \
    "$scratch/server.c" "$root/lib/libdray.a" -lm -o "$scratch/dray"

expect_rejected() {
    local output
    if output=$("$scratch/dray" serve "$@" 2>&1); then
        printf 'unexpected success: %s\n' "$*" >&2
        return 1
    fi
    if ! grep -q 'Usage:.*serve \[--port PORT\]' <<<"$output" ||
        grep -q 'server called' <<<"$output"; then
        printf 'invalid arguments reached server for %s: %s\n' "$*" "$output" >&2
        return 1
    fi
}

for value in 0 -1 65536 8080junk nope 999999999999999999999; do
    expect_rejected --port "$value"
done
expect_rejected --port
expect_rejected --unknown
expect_rejected --port 8080 extra

output=$("$scratch/dray" serve 2>&1 || true)
grep -q 'server called for port 8080' <<<"$output"
output=$("$scratch/dray" serve --port 65535 2>&1 || true)
grep -q 'server called for port 65535' <<<"$output"
printf 'Serve argument checks passed without starting a server.\n'
