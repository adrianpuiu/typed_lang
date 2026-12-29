#!/usr/bin/env bash
# Local self-test for the composite action helper. Uses built binaries from build/
# unless BIN/MOCK override them; never touches the network.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
mcpcheck="${BIN:-$repo_root/mcpcheck/build/mcpcheck}"
mock="${MOCK:-$repo_root/mcpcheck/build/mock_server}"
helper="$repo_root/mcpcheck/scripts/action-run.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

[[ -x "$mcpcheck" && -x "$mock" ]] || {
  echo "action-selftest: build mcpcheck and mock_server first" >&2
  exit 2
}

out_file="$tmp/github-output"
: > "$out_file"

# 1. Passing conform run with JUnit + SARIF reports.
set +e
GITHUB_OUTPUT="$out_file" \
INPUT_COMMAND=conform \
INPUT_SERVER="$mock ok" \
INPUT_ARGS="--protocol 2025-11-25 --timeout-ms 5000" \
INPUT_JUNIT="$tmp/conform.xml" \
INPUT_SARIF="$tmp/conform.sarif" \
INPUT_MCPCHECK_BIN="$mcpcheck" \
  bash "$helper" >"$tmp/conform.log" 2>&1
rc=$?
set -e
[[ $rc -eq 0 ]] || { echo "action-selftest: conform expected 0, got $rc" >&2; cat "$tmp/conform.log" >&2; exit 1; }
[[ -s "$tmp/conform.xml" ]] || { echo "action-selftest: missing conform JUnit" >&2; exit 1; }
[[ -s "$tmp/conform.sarif" ]] || { echo "action-selftest: missing conform SARIF" >&2; exit 1; }
grep -q 'tests="12"' "$tmp/conform.xml" || { echo "action-selftest: unexpected JUnit count" >&2; exit 1; }
grep -q '"version":"2.1.0"' "$tmp/conform.sarif" || { echo "action-selftest: bad SARIF version" >&2; exit 1; }
grep -q '^exit-code=0$' "$out_file" || { echo "action-selftest: output exit-code=0 missing" >&2; exit 1; }

# 2. Failing fuzz run must propagate exit 1 and still write reports.
set +e
GITHUB_OUTPUT="$out_file" \
INPUT_COMMAND=fuzz \
INPUT_SERVER="$mock crash-on-schema-edge" \
INPUT_ARGS="--seed 7 --cases 10 --shrink-steps 64 --timeout-ms 2000" \
INPUT_JUNIT="$tmp/fuzz.xml" \
INPUT_SARIF="$tmp/fuzz.sarif" \
INPUT_MCPCHECK_BIN="$mcpcheck" \
  bash "$helper" >"$tmp/fuzz.log" 2>&1
rc=$?
set -e
[[ $rc -eq 1 ]] || { echo "action-selftest: fuzz expected 1, got $rc" >&2; cat "$tmp/fuzz.log" >&2; exit 1; }
grep -q 'failures="1"' "$tmp/fuzz.xml" || { echo "action-selftest: expected fuzz failure in JUnit" >&2; exit 1; }
grep -q '"ruleId":"fuzz/crash"' "$tmp/fuzz.sarif" || { echo "action-selftest: expected fuzz/crash in SARIF" >&2; exit 1; }
grep -q '^exit-code=1$' "$out_file" || { echo "action-selftest: output exit-code=1 missing" >&2; exit 1; }

# 2b. fail-on-finding=false succeeds while still reporting exit-code=1.
set +e
GITHUB_OUTPUT="$out_file" \
INPUT_COMMAND=fuzz \
INPUT_SERVER="$mock crash-on-schema-edge" \
INPUT_ARGS="--seed 7 --cases 10 --shrink-steps 64 --timeout-ms 2000" \
INPUT_FAIL_ON_FINDING=false \
INPUT_JUNIT="$tmp/fuzz-soft.xml" \
INPUT_SARIF="$tmp/fuzz-soft.sarif" \
INPUT_MCPCHECK_BIN="$mcpcheck" \
  bash "$helper" >"$tmp/fuzz-soft.log" 2>&1
rc=$?
set -e
[[ $rc -eq 0 ]] || { echo "action-selftest: soft fuzz expected 0, got $rc" >&2; cat "$tmp/fuzz-soft.log" >&2; exit 1; }
grep -q '^exit-code=1$' "$out_file" || { echo "action-selftest: soft output exit-code=1 missing" >&2; exit 1; }

# 3. Missing inputs fail as harness/config with exit 2.
set +e
INPUT_COMMAND=bogus INPUT_SERVER="$mock ok" INPUT_MCPCHECK_BIN="$mcpcheck" \
  bash "$helper" >"$tmp/bad.log" 2>&1
rc=$?
set -e
[[ $rc -eq 2 ]] || { echo "action-selftest: unknown command expected 2, got $rc" >&2; exit 1; }

echo "action-selftest: ok"
