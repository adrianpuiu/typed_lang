#!/usr/bin/env bash
# Reproducible E3 dogfood run against five pinned open-source stdio MCP servers.
# Requires Node/npx, uv/uvx, python3, git, and network access for first-time package fetch.
# Uses MCPCHECK_BIN (default: build/mcpcheck) and writes logs/bundles under WORKDIR.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
mcpcheck="${MCPCHECK_BIN:-$repo_root/mcpcheck/build/mcpcheck}"
workdir="${WORKDIR:-/tmp/opencode/mcpcheck-dogfood}"
[[ -x "$mcpcheck" ]] || { echo "dogfood: build mcpcheck first ($mcpcheck missing)" >&2; exit 2; }
mkdir -p "$workdir/logs" "$workdir/fsroot"
git -C "$workdir" init -q "$workdir/gitrepo" 2>/dev/null || true
if [ ! -d "$workdir/gitrepo/.git" ]; then
  git init -q "$workdir/gitrepo"
  (
    cd "$workdir/gitrepo"
    echo hi > README.md
    git add README.md
    git -c user.name=Dogfood -c user.email=dogfood@example.com commit -q -m init
  )
fi

script='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"mcpcheck","version":"0.1.0"}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
'

run_server() {
  local name="$1"; shift
  local dir="$workdir/$name"
  rm -rf "$dir"; mkdir -p "$dir"
  local wrap_rc=0 replay_rc=0 conform_rc=0 fuzz_rc=0
  printf '%s' "$script" | timeout 120 "$mcpcheck" wrap --out "$dir/bundle" -- "$@" \
    >"$workdir/logs/$name-wrap.out" 2>"$workdir/logs/$name-wrap.err" || wrap_rc=$?
  timeout 120 "$mcpcheck" replay --ci --bundle "$dir/bundle" -- "$@" \
    >"$workdir/logs/$name-replay.out" 2>"$workdir/logs/$name-replay.err" || replay_rc=$?
  timeout 240 "$mcpcheck" conform --protocol all --timeout-ms 3000 \
    --junit "$workdir/logs/$name-conform.xml" --sarif "$workdir/logs/$name-conform.sarif" -- "$@" \
    >"$workdir/logs/$name-conform.out" 2>"$workdir/logs/$name-conform.err" || conform_rc=$?
  timeout 150 "$mcpcheck" fuzz --seed 7 --cases 3 --time-box-ms 60000 --shrink-steps 16 \
    --timeout-ms 15000 --protocol 2025-06-18 \
    --junit "$workdir/logs/$name-fuzz.xml" --sarif "$workdir/logs/$name-fuzz.sarif" -- "$@" \
    >"$workdir/logs/$name-fuzz.out" 2>"$workdir/logs/$name-fuzz.err" || fuzz_rc=$?
  local conform_failures=0
  if [ -f "$workdir/logs/$name-conform.err" ]; then
    conform_failures="$(grep -c '^FAIL ' "$workdir/logs/$name-conform.err" || true)"
  fi
  printf '%-20s wrap=%s replay=%s conform=%s(failures=%s) fuzz=%s\n' \
    "$name" "$wrap_rc" "$replay_rc" "$conform_rc" "$conform_failures" "$fuzz_rc"
}

run_server filesystem npx -y @modelcontextprotocol/server-filesystem@2.6.0 "$workdir/fsroot"
run_server memory npx -y @modelcontextprotocol/server-memory@2.2.4
run_server sequential-thinking npx -y @modelcontextprotocol/server-sequential-thinking@2.2.2
run_server everything npx -y @modelcontextprotocol/server-everything@2.5.1
run_server git uvx --from mcp-server-git==2026.12.25 mcp-server-git --repository "$workdir/gitrepo"
