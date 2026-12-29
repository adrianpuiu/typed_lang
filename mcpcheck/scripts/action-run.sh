#!/usr/bin/env bash
# Composite GitHub Action helper: build mcpcheck if needed, run the requested
# subcommand against the exact server argv, write outputs, and propagate its exit code.
set -euo pipefail

die() {
  echo "mcpcheck-action: $*" >&2
  exit 2
}

command="${INPUT_COMMAND:-}"
server="${INPUT_SERVER:-}"
args="${INPUT_ARGS:-}"
bundle="${INPUT_BUNDLE:-}"
junit="${INPUT_JUNIT:-}"
sarif="${INPUT_SARIF:-}"
mcpcheck_bin="${INPUT_MCPCHECK_BIN:-}"
blood_version="${INPUT_BLOOD_VERSION:-0.0.25}"
fail_on_finding="${INPUT_FAIL_ON_FINDING:-true}"

[[ -n "$command" ]] || die "command input is required"
[[ -n "$server" ]] || die "server input is required"
case "$command" in
  wrap|replay|conform|fuzz) ;;
  *) die "unknown command: $command" ;;
esac

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_mcpcheck="$(cd "$script_dir/.." && pwd)"

split_argv() {
  python3 - "$1" <<'PY'
import shlex
import sys
for word in shlex.split(sys.argv[1]):
    print(word)
PY
}

mapfile -t extra_argv < <(split_argv "$args")
mapfile -t server_argv < <(split_argv "$server")
(( ${#server_argv[@]} > 0 )) || die "server input parsed to no command"

if [[ -z "$mcpcheck_bin" ]]; then
  if ! command -v blood >/dev/null 2>&1; then
    curl -fsSL https://blood-lang.org/install.sh | sh -s -- --version "$blood_version"
    export PATH="$HOME/.blood/bin:$PATH"
  fi
  have="$(blood --version | awk '{print $2}')"
  if [[ "$have" != "$blood_version" ]]; then
    die "Blood $blood_version required, found $have"
  fi
  build_root="${RUNNER_TEMP:-/tmp/opencode}/mcpcheck-build"
  mkdir -p "$build_root"
  out="$build_root/mcpcheck"
  (cd "$repo_mcpcheck" && blood build mcpcheck.main -o "$out")
  mcpcheck_bin="$out"
fi
[[ -x "$mcpcheck_bin" ]] || die "mcpcheck binary is not executable: $mcpcheck_bin"

has_flag() {
  local want="$1"
  local a
  for a in "$@"; do
    if [[ "$a" == "$want" || "$a" == "$want="* ]]; then
      return 0
    fi
  done
  return 1
}

cmd=("$mcpcheck_bin" "$command")
case "$command" in
  wrap)
    if [[ -n "$bundle" ]] && ! has_flag --out ${extra_argv[@]+"${extra_argv[@]}"}; then
      cmd+=(--out "$bundle")
    fi
    ;;
  replay)
    if [[ -n "$bundle" ]] && ! has_flag --bundle ${extra_argv[@]+"${extra_argv[@]}"}; then
      cmd+=(--bundle "$bundle")
    fi
    ;;
esac
cmd+=(${extra_argv[@]+"${extra_argv[@]}"})
if [[ "$command" == "replay" || "$command" == "conform" || "$command" == "fuzz" ]]; then
  [[ -n "$junit" ]] && cmd+=(--junit "$junit")
  [[ -n "$sarif" ]] && cmd+=(--sarif "$sarif")
fi
cmd+=(-- "${server_argv[@]}")

set +e
"${cmd[@]}"
code=$?
set -e

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    echo "exit-code=$code"
    echo "junit=$junit"
    echo "sarif=$sarif"
  } >> "$GITHUB_OUTPUT"
fi
case "$fail_on_finding" in
  true) ;;
  false)
    if [[ "$code" -eq 1 ]]; then
      exit 0
    fi
    ;;
  *) die "fail-on-finding must be true or false, got: $fail_on_finding" ;;
esac
exit "$code"
