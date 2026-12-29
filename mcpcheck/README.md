# mcpcheck

`mcpcheck` records, replays, and checks Model Context Protocol (MCP) servers that speak
newline-delimited JSON-RPC 2.0 over stdio. It is a standalone Blood workspace: one native
binary, no FFI, no network, and unmodified vendored copies of Blood's `pkg/jsonrpc`,
`pkg/mcp`, and `pkg/mcp/stdio` (from commit `0b6e712`, built with Blood `v0.0.25`).

Status: E1 + E2 + E3 **complete and green** (2026-12-29, Blood 0.0.25 + Clang 21.1.8):
`blood check` clean, VM lane 90/90, native unit 101/101, full native lane 111/111 (10
integration tests), purity guard clean. Implemented: `wrap`, `replay --ci`, full 15-check
conformance across the three revisions (35 cases), schema-driven `fuzz` with shrinking and
`bt1_` replay tokens, JUnit + SARIF 2.1.0 reports, composite GitHub Action, and a five-server dogfood report (`docs/dogfood-report.md`).

## Build and test

Requires Blood `0.0.25` and Clang 16+ for native lanes; the VM unit lane needs only Blood.

```sh
cd mcpcheck
blood check apps/mcpcheck fixtures/mock_server
blood test --engine vm --skip-tag native --skip-tag integration -k mcpcheck
blood build mcpcheck.main -o build/mcpcheck
blood build mock_server.main -o build/mock_server
MCPCHECK_BIN="$PWD/build/mcpcheck" MOCK_SERVER="$PWD/build/mock_server" \
  blood test --engine native -k mcpcheck --timeout 120
```

## Usage

`argv` splits at the first literal `--`: mcpcheck options come first, the exact server
command after it (no shell, exact argv, later `--` and flags pass through untouched).

```sh
# Record one session (stdin is the client; server stdout is forwarded to stdout).
mcpcheck wrap --out bundle -- mock-server ok

# Replay the recorded session and report the first divergence.
mcpcheck replay --ci --bundle bundle --junit replay.xml -- mock-server ok

# Run conformance checks (all revisions by default; 35 cases).
mcpcheck conform --protocol all --sarif conform.sarif -- mock-server ok

# Fuzz tool calls, shrink the first finding, and replay a witness token.
mcpcheck fuzz --seed 7 --cases 25 --time-box-ms 30000 --junit fuzz.xml --sarif fuzz.sarif -- mock-server ok
mcpcheck fuzz --replay bt1_... -- mock-server ok
```

`fixtures/mock_server` is a known-conformant MCP server (`pkg/mcp` + `mcp.stdio.Runner`)
with bug modes selected by its first argument: `ok`, `schema-drift`, `hang`, `crash-mid`,
`extra-frame`, `exit-early`, `exit-1`, `malformed-line`, `noisy-stderr`, `wrong-error`,
`missing-init-gate`, `modern-bad-envelope`, `crash-on-schema-edge`, `oversize-reject`, and
`slow`, and `notify-before`.

### Exit codes

| Code | Meaning |
|---|---|
| 0 | all checks passed, replay matched, no findings |
| 1 | at least one replay divergence, failed conformance check, or fuzz finding |
| 2 | usage, bundle, token, spawn, or report-writing error |

## Bundle format (version 1)

A bundle is a directory with `manifest.json` (written last, atomically), `frames.jsonl`
(one JSON object per wire frame with base64 exact bytes and SHA-256), and `stderr.bin`
(raw captured server stderr). Frame order and direction are the replay contract; timestamps
and `cwd` are metadata and are never compared. Replay compares expected server frames
byte-for-byte and stops at the first divergence.

**Bundles can contain everything the server sent, including secrets.** No environment values
are recorded, but treat bundles as sensitive CI artifacts; redaction is not implemented.

## GitHub Action

```yaml
- uses: your-org/typed_lang@main
  with:
    command: conform
    server: npx -y @modelcontextprotocol/server-everything@2.5.1
    args: --protocol all --timeout-ms 5000
    junit: reports/conform.xml
    sarif: reports/conform.sarif
```

The action builds `mcpcheck` from the checked-out workspace with Blood `0.0.25` unless
`mcpcheck-bin` is supplied, runs the chosen subcommand against the exact server argv, uploads
requested JUnit/SARIF artifacts, and propagates exit codes. See `action.yml` for inputs and
`mcpcheck/scripts/action-selftest.sh` for the local self-test.

## Limitations (E1+)

- `wrap` is single-threaded and line-at-a-time: it writes one complete client line, then
  drains server output for a 50 ms idle window before the next line (so piped bulk input still
  records real interleaving). A server that exits only while `wrap` is blocked waiting for the
  client's next input, or a response slower than the idle window, is an E2 hardening item;
  every failure path is still deadline-bounded and reaped via `IoChild.abort`.
- Replay is lockstep and byte-exact by design: async notifications are replayed in recorded
  order, and mcpcheck never synthesizes client answers that were not recorded.
- Conformance covers the 15-check table across the three revisions; `--protocol all` runs
  35 cases (`2025-06-18`: 12, `2025-11-25`: 12, `2026-07-28`: 11). Replay and fuzz are
  stdio-only and deterministic by seed; `wrap` records only what crossed the wire.
