# E3 dogfood report — five pinned open-source stdio MCP servers

Date: 2026-12-29
Toolchain: `mcpcheck` built from this workspace with Blood `0.0.25` + Ubuntu Clang 21.1.8
Runner: Linux x86_64, Node v24.22.0 / npm 11.19.1, `uv`/`uvx` available, network used only to fetch pinned packages.

## Pinned servers and commands

| Server | Pinned package | Command |
|---|---|---|
| filesystem | `@modelcontextprotocol/server-filesystem@2.6.0` | `npx -y @modelcontextprotocol/server-filesystem@2.6.0 <fsroot>` |
| memory | `@modelcontextprotocol/server-memory@2.2.4` | `npx -y @modelcontextprotocol/server-memory@2.2.4` |
| sequential-thinking | `@modelcontextprotocol/server-sequential-thinking@2.2.2` | `npx -y @modelcontextprotocol/server-sequential-thinking@2.2.2` |
| everything | `@modelcontextprotocol/server-everything@2.5.1` | `npx -y @modelcontextprotocol/server-everything@2.5.1` |
| git | `mcp-server-git@2026.12.25` (PyPI) | `uvx --from mcp-server-git==2026.12.25 mcp-server-git --repository <gitrepo>` |

Reproduce with `mcpcheck/scripts/dogfood.sh` (wrap/replay use the fixed scripted session
`initialize (2025-06-18)`, `notifications/initialized`, `tools/list`; conform runs
`--protocol all --timeout-ms 3000`; fuzz runs seed 7, 3 cases, 60 s time-box, 16 shrink steps,
15 s per-call timeout, protocol 2025-06-18).

## Results

| Server | wrap → replay | conform --protocol all (35 cases) | bounded fuzz (3 cases) |
|---|---|---|---|
| filesystem 2.6.0 | pass (5 frames, replay pass) | exit 1, **18 failures** | exit 0, clean |
| memory 2.2.4 | pass (5 frames, replay pass) | exit 1, **18 failures** | exit 0, clean |
| sequential-thinking 2.2.2 | pass (5 frames, replay pass) | exit 1, **18 failures** | exit 0, clean |
| everything 2.5.1 | pass (5 frames, replay pass) | exit 1, **18 failures** | exit 0, clean after 2 harness fixes (see below) |
| git 2026.12.25 | pass (5 frames, replay pass) | exit 1, **19 failures** | exit 0, clean |

JUnit and SARIF reports were written for every conform/fuzz run (`--junit`, `--sarif`) and
parsed/produced as expected; `replay --ci` produced exit 0 for all five recorded sessions.

## Triage

### Harness issues found and fixed

1. **Unbounded numeric schema defaults ignored** (found on `everything` tool
   `trigger-long-running-operation`): the generator drew `duration` in 0..100, producing a
   97 s sleep that exceeded the dogfood call deadline. Fixed `schema_gen.blood` to honor a
   numeric `default` when no `minimum`/`maximum` is declared (so `duration` defaults to 10 s),
   with VM regression test `schema gen uses a numeric default when unbounded`.
2. **Notification lines before tool responses misread as responses** (found on `everything`
   tool `trigger-log-messages`): fuzz treated a `notifications/progress` line as a response
   with a missing id. Fixed `fuzz.blood` to skip bounded valid JSON-RPC notifications before
   the matching response; added mock mode `notify-before` and integration regression test
   `notify-before fuzz passes`.
3. **Dogfood timeout configuration** (not a harness defect): `everything` legitimately sleeps
   10 s for `trigger-long-running-operation`, so the dogfood fuzz run uses
   `--timeout-ms 15000`; the default 5 s or the initial 1 s would report a timeout on that
   schema-valid call.

After the two fixes, all five servers' bounded fuzz runs were clean (exit 0, no findings).

### Server non-conformances / protocol gaps (triage: server or spec-support, not harness bugs)

All four TypeScript reference servers fail the same 18 of 35 checks; the Python git server
fails 19:

| Check | Behavior observed | Triage |
|---|---|---|
| C02 `jsonrpc/parse-error` (both handshake versions + modern) | All five servers ignore a malformed JSON line (no response before deadline); direct pipe tests confirm silence. | Server non-conformance vs JSON-RPC 2.0 parse error `-32700`. |
| C03 `jsonrpc/invalid-request` (both handshake versions + modern) | `id: null` and batch array requests get no response on all five servers. | Server non-conformance vs `-32600`. |
| C05 `jsonrpc/invalid-params` (handshake versions) | TS servers ignore `tools/call` with `params: []`; git returns `-32600` instead of `-32602`. | Server non-conformance vs `-32602` (modern probe with missing `name` passes on the TS servers). |
| C06 `encoding/bad-utf8` (both handshake versions + modern) | TS servers ignore the invalid-UTF-8 line; git server returns no parse error. | Server non-conformance vs `-32700`. |
| C07 `limits/oversized-frame` (both handshake versions + modern) | TS servers ignore the >4 MiB line; git server returns a success/other reply instead of `-32600`. | Server non-conformance vs `-32600` + resync. |
| C10 `handshake/pre-init-gate` (both handshake versions) | TS servers answer `tools/list` before `initialize` with a success result; git returns `-32602` instead of `-32600`. | Server non-conformance vs pre-init gate. |
| C11 `handshake/ready-and-duplicate` (both handshake versions) | A second `initialize` succeeds on all five servers. | Server non-conformance vs `-32600` on duplicate initialize. |
| C13 `modern/stateless-discover` (modern; git only) | `server/discover` passes, then removed `initialize` returns `-32022` instead of `-32601`. | Git server does not implement the 2026-07-28 removed-method behavior; modern revision support gap. |

No P0 harness defects remain open. `wrap`/`replay` worked unchanged against all five real
servers; `conform` isolated failures correctly in fresh processes without hangs or crashes;
bounded fuzzing completed against each server.

## Known limitations carried forward

- `wrap` remains single-threaded line-at-a-time with a 50 ms idle drain (server exit while
  waiting for the next client input, or a response slower than the idle window, is a residual).
- Dogfood needs network access for first-time `npx`/`uvx` package fetch and a generous
  per-call timeout for servers with intentionally long-running tools.
- Bundle artifacts can contain sensitive MCP payloads; no redaction is implemented.
- Linux x86_64 is the gate authority; the macOS smoke workflow is authored but not run locally.
