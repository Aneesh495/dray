#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BIN="$ROOT_DIR/bin/dray"

echo "=== Running Dray CLI Workflow Integration Test ==="

if [ ! -f "$BIN" ]; then
    echo "Building dray binary first..."
    make -C "$ROOT_DIR/src/c" all
fi

echo "1. Testing verify subcommand..."
"$BIN" verify

echo "Testing rejection of a nonfinite verification distance..."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
cat > "$scratch/solver.c" <<'C'
#include "dray_internal.h"
#include <math.h>
#include <stdlib.h>
dray_solution_t* injected_solve_quick(const dray_problem_t* problem) {
    (void)problem;
    dray_solution_t* result = calloc(1, sizeof(*result));
    if (result) {
        result->is_feasible = true;
        result->total_distance = NAN;
    }
    return result;
}
C
"${CC:-cc}" -I"$ROOT_DIR/src/c/include" -Ddray_solve_quick=injected_solve_quick \
    "$ROOT_DIR/src/c/src/dray_cli.c" "$scratch/solver.c" "$ROOT_DIR/lib/libdray.a" -lm -o "$scratch/dray"
if "$scratch/dray" verify >"$scratch/out" 2>&1; then
    cat "$scratch/out"
    echo "Verification accepted a nonfinite distance" >&2
    exit 1
fi
grep -q "Verification FAILED: distance mismatch" "$scratch/out"

echo "Testing rejection of unexpected arguments to argument-free commands..."
bad=0
for command in demo bench verify help --help -h; do
    status=0
    "$BIN" "$command" unexpected >"$scratch/out" 2>"$scratch/err" || status=$?
    if [[ "$status" != 2 ]] || ! grep -Fq "Unexpected argument for $command" "$scratch/err" || [[ -s "$scratch/out" ]]; then
        printf '%s incorrectly handled extra argument (exit %s)\n' "$command" "$status" >&2
        bad=1
    fi
done
test "$bad" -eq 0

echo "2. Testing demo subcommand..."
"$BIN" demo > /dev/null

echo "3. Testing bench subcommand..."
"$BIN" bench > /dev/null

echo "4. Testing help subcommand..."
"$BIN" help > /dev/null

echo "CLI Workflow Test PASSED!"
exit 0
