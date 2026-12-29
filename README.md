# typed_lang — Blood research & mcpcheck

This repository contains two related deliverables built on **Blood** (pinned to `v0.0.25`):

1. **`mcpcheck`** — a standalone Blood CLI that records, replays, conformance-checks, and
   fuzzes local Model Context Protocol (MCP) servers over newline-delimited JSON-RPC stdio.
2. **Blood deep-dive research** — an evidence-backed strengths/weaknesses analysis and the
   RUP Inception → Construction artifacts that drove the `mcpcheck` implementation.

## Status

`mcpcheck` **E1–E3 are complete** on Linux x86_64 (Blood `0.0.25`, Ubuntu Clang 21.1.8):

| Gate | Status |
|---|---|
| Elaboration (E1 executable architecture baseline) | **PASS** — `docs/rup/elaboration/gate.md` |
| Construction (E2 protocol matrix + fuzz/SARIF, E3 dogfood + action) | **PASS** — `docs/rup/construction/gate.md` |
| Transition (production rollout / acceptance sign-off) | pending — `docs/rup/transition/gate.md` |

Verified locally: `blood check` clean, VM 90/90, native unit 101/101, full native 111/111
(10 integration tests), composite-action helper self-test ok, capability purity guard clean.
Five pinned open-source MCP servers were exercised; see
[`docs/dogfood-report.md`](docs/dogfood-report.md).

## Quick start

Requirements: Blood `0.0.25`, Clang 16+, Linux x86_64 (macOS smoke is supported in CI;
Windows is deferred).

```sh
git clone https://github.com/adrianpuiu/typed_lang.git
cd typed_lang/mcpcheck

blood check apps/mcpcheck fixtures/mock_server
blood test --engine vm --skip-tag native --skip-tag integration -k mcpcheck

blood build mcpcheck.main -o build/mcpcheck
blood build mock_server.main -o build/mock_server

MCPCHECK_BIN="$PWD/build/mcpcheck" MOCK_SERVER="$PWD/build/mock_server" \
  blood test --engine native -k mcpcheck --timeout 180
```

### Using `mcpcheck`

`argv` splits at the first literal `--`: mcpcheck options first, the exact server command
after it (no shell, later `--`/`--help` pass through untouched).

```sh
# Record one client session into a bundle (stdin is the client; server stdout is forwarded).
./build/mcpcheck wrap --out bundle -- mock-server ok

# Replay byte-for-byte and report the first divergence.
./build/mcpcheck replay --ci --bundle bundle --junit replay.xml --sarif replay.sarif -- mock-server ok

# Full 15-check conformance table across 2025-06-18, 2025-11-25, and 2026-07-28.
./build/mcpcheck conform --protocol all --junit conform.xml --sarif conform.sarif -- mock-server ok

# Bounded schema-driven fuzzing with shrinking and bt1_ witness replay.
./build/mcpcheck fuzz --seed 7 --cases 25 --time-box-ms 30000 --junit fuzz.xml --sarif fuzz.sarif -- mock-server ok
./build/mcpcheck fuzz --replay bt1_... -- mock-server ok
```

`mock_server` is built from [`mcpcheck/fixtures/mock_server`](mcpcheck/fixtures/mock_server)
and supports `ok` plus bug modes (`schema-drift`, `hang`, `crash-mid`, `extra-frame`,
`exit-early`, `exit-1`, `malformed-line`, `noisy-stderr`, `wrong-error`,
`missing-init-gate`, `modern-bad-envelope`, `crash-on-schema-edge`, `oversize-reject`,
`slow`, `notify-before`).

Exit codes: `0` pass, `1` finding (replay divergence, failed check, or fuzz finding),
`2` usage/bundle/token/spawn/report-writing harness error.

### GitHub Action

The root [`action.yml`](action.yml) builds `mcpcheck` from this repository with Blood
`0.0.25` (or uses a supplied `mcpcheck-bin`), runs the requested subcommand against the exact
server argv, uploads JUnit/SARIF artifacts, and propagates the exit code. Set
`fail-on-finding: 'false'` to succeed on findings while still exposing the `exit-code` output
and uploading reports.

```yaml
- uses: adrianpuiu/typed_lang@main
  with:
    command: conform
    server: npx -y @modelcontextprotocol/server-everything@2.5.1
    args: --protocol all --timeout-ms 5000
    junit: reports/conform.xml
    sarif: reports/conform.sarif
```

See `mcpcheck/README.md` for full CLI details and `mcpcheck/scripts/action-selftest.sh` for
the local self-test.

## Repository layout

```text
.
├── action.yml                  # composite GitHub Action
├── docs/
│   ├── blood-deep-dive.md      # Blood strengths/weaknesses deep dive
│   ├── dogfood-report.md       # five-server E3 dogfood + triage
│   └── rup/                    # RUP inception/elaboration/construction/transition artifacts
├── mcpcheck/                   # Blood workspace (standalone spike)
│   ├── apps/mcpcheck/          # CLI, wire/bundle/replay/conform/fuzz/SARIF modules + tests
│   ├── fixtures/mock_server/   # stdio mock server with bug modes
│   ├── scripts/                # action helper, action self-test, dogfood runner
│   ├── tests/fixtures/         # golden SARIF snapshot
│   ├── vendor/                 # unmodified pkg/jsonrpc, pkg/mcp, pkg/mcp/stdio
│   └── README.md               # component documentation
└── .github/workflows/          # E1 Linux/macOS lanes, action self-test, purity guard
```

## Documentation

- [`docs/README.md`](docs/README.md) — documentation map and RUP phase status
- [`docs/dogfood-report.md`](docs/dogfood-report.md) — real-server results and triage
- [`docs/blood-deep-dive.md`](docs/blood-deep-dive.md) — Blood language/toolchain deep dive
- [`docs/rup/`](docs/rup/) — vision, risk list, architecture, test plan, iteration plans,
  release notes, deployment plan, and phase gates
- [`mcpcheck/README.md`](mcpcheck/README.md) — `mcpcheck` usage, bundle format, limitations
- [`CONTRIBUTING.md`](CONTRIBUTING.md) — development workflow and test lanes
- [`SECURITY.md`](SECURITY.md) — capability model and bundle/security notes

## Security & privacy

`mcpcheck` runs local child processes with explicit argv (no shell), has no network/TLS/FFI
surface, and requests only `.Fs`, `.Process`, `.Stdio`, `.Env`, `.Clock` capabilities.
**Recorded bundles can contain everything a server sent, including secrets** — no redaction
is implemented; treat bundles as sensitive CI artifacts. Server output is untrusted input
and is framed/parsed with bounded memory and safe escaping. See [`SECURITY.md`](SECURITY.md).

## Known limitations

- `wrap` is single-threaded, line-at-a-time, with a 50 ms idle window: a server that exits
  while `wrap` waits for the next client input, or responds slower than the idle window, is
  a documented residual (all paths remain deadline-bounded and reaped).
- `conform --protocol all` targets the pinned protocol contract; older real-world servers
  fail checks such as parse-error, invalid-request, bad-utf8, oversized-frame, pre-init gate,
  duplicate initialize, and git's modern removed-method handling (see dogfood report).
- macOS smoke and action workflows are authored; Linux x86_64 is the gate authority.
- Windows is deferred; no network/TLS/HTTP transports; no bundle redaction.
