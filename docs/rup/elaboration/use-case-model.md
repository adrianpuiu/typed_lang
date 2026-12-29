# use-case-model

Scope: Elaboration use cases for the `mcpcheck` MVP — a standalone Blood CLI that records, replays, conformance-checks, and fuzzes local MCP servers over stdio. Product, transport, and build constraints are in [architecture.md](architecture.md); test and iteration detail are in [test-plan.md](test-plan.md) and [iteration-plan.md](iteration-plan.md).

## Actors

- **CI operator / release engineer (primary):** runs `mcpcheck` in CI or locally on every server change, reads pass/fail plus JUnit/SARIF artifacts, and gates releases on the exit code.
- **MCP server author / developer (primary):** records a known-good client session, replays it against a new build, and uses the first divergent frame to debug a regression; runs conformance and fuzz suites while developing.
- **Agent / client integrator (secondary):** wraps a real stdio MCP server during an agent session to capture a reproducible bundle for bug reports or regression tests, then hands the bundle to the server author or CI.
- **Protocol conformance auditor (secondary):** runs the conformance matrix across MCP protocol revisions and inspects per-check, per-version results; uses fuzzing to probe untrusted local servers.
- **Server under test (supporting external process):** an arbitrary language/runtime stdio MCP server launched from an explicit command line. `mcpcheck` never imports or links server code.
- **CI system (supporting):** invokes the CLI, collects JUnit XML (E1) and SARIF JSON (E2), and publishes artifacts. Examples include GitHub Actions; no CI-specific logic lives in the core engine.

Out of MVP scope: remote HTTP/SSE/WebSocket MCP transports, hosted servers, TLS/auth, MCP registries, and graphical UIs.

## Key use cases

| ID | Use case | Primary actor | Command | Slice |
|---|---|---|---|---|
| UC-1 | Record a stdio session as a deterministic bundle | Client integrator / server author | `mcpcheck wrap` | E1 |
| UC-2 | Replay a bundle and report the first divergence | Server author / CI operator | `mcpcheck replay --ci` | E1 |
| UC-3 | Check protocol conformance across the version matrix | Protocol auditor / CI operator | `mcpcheck conform` | E1 (5 checks) → E2 (full matrix) |
| UC-4 | Fuzz tool calls from tool schemas and shrink a witness | Server author / protocol auditor | `mcpcheck fuzz` | E2 |
| UC-5 | Emit CI reports and stable exit codes | CI operator | `--junit`, `--sarif` on UC-2–UC-4 | E1 (JUnit) → E2 (SARIF) |

### UC-1 — Record a stdio session (`wrap`)

**Goal:** capture a real client↔server session as a deterministic, replayable fixture without changing the server or the client.

**Preconditions:** server is launchable as a local argv command using newline-delimited JSON-RPC on stdin/stdout; output bundle directory is writable.

**Main flow:**

1. Operator runs `mcpcheck wrap --out <bundle> [--cwd DIR] [--max-frame-bytes N] -- <server argv...>` and points an MCP client at `mcpcheck wrap` as the server command.
2. `mcpcheck` spawns the child with piped stdin/stdout/stderr, exactly the given argv (no shell interpretation), in its own process group.
3. It forwards client bytes to the child's stdin and child stdout bytes back to the client unchanged, while teeing framed copies into the session transcript. Server stderr is captured separately and never mixed into stdout.
4. Each recorded frame is tagged with sequence number, direction, relative monotonic offset (debug metadata only), and exact wire bytes (including line terminator). The manifest records schema/format version, tool version, argv, cwd, child exit status, frame count, and SHA-256 of the transcript.
5. When client stdin reaches EOF, `mcpcheck` closes child stdin, waits a bounded time for child exit, drains remaining output/stderr, writes the manifest atomically, and exits `0`. A server non-zero exit is recorded as data, not a harness failure.

**Alternatives / failures:**

- Server exits before client stdin closes: `wrap` finishes the transcript, cancels the blocked stdin pump, records the exit status, and terminates without hanging.
- Server ignores stdin EOF or blocks: bounded shutdown timeout aborts the child process group, marks the bundle incomplete, and exits `2`.
- Frame exceeds `--max-frame-bytes`: the overlong line is recorded as an overlong-frame event and reported; forwarding still preserves raw bytes so the client sees the server's real behavior.
- Bundle path cannot be created/written: exit `2` with no partial manifest presented as valid.

**Acceptance:**

- Replaying the bundle against the same server command passes deterministically.
- Raw wire bytes survive round-trip exactly, including CRLF vs LF, final line without newline, invalid UTF-8 responses, and binary stderr.
- Manifest contains no environment-variable values (inherited environment is never serialized).
- `wrap` remains transparent to a normal client session; an early-exit server test does not hang.

### UC-2 — Replay a bundle and report the first divergence (`replay --ci`)

**Goal:** detect behavioral drift between a recorded baseline and a server build, with exact first-divergent-frame evidence and a CI-friendly verdict.

**Preconditions:** a valid bundle produced by UC-1 (or checked in as a golden fixture); server command under test.

**Main flow:**

1. Operator runs `mcpcheck replay --ci --bundle <bundle> [--junit FILE] [--timeout-ms N] -- <server argv...>`.
2. Load and validate the bundle: format version, JSONL parse, frame count, SHA-256 checksum, size bounds. Any corruption is a configuration/I/O error (exit `2`).
3. Group the transcript into lockstep turns: each client→server frame plus the contiguous block of server→client frames recorded after it and before the next client→server frame. Timestamps are ignored.
4. Spawn the server and, for each turn, write the recorded client frame raw, then read exactly the recorded number of server frames within the turn's deadline. Compare each server frame byte-for-byte with the recording.
5. On the first mismatch, stop comparing and report: frame sequence, turn index, originating client method/id (when parseable), expected raw frame, actual raw frame, semantic diff of top-level JSON fields (or raw text diff when non-JSON), and bounded stderr tail. Record one failing test case in JUnit.
6. After the last turn, close child stdin, wait bounded for exit, reject extra server frames on stdout, and compare exit status against the manifest when recorded.
7. Exit `0` when everything matches; exit `1` on divergence; emit human and optional JUnit output.

**Alternatives / failures:**

- Server exits early or crashes: failure class `UnexpectedExit` with exit status and stderr tail.
- Server sends nothing for an expected frame: failure class `Timeout` naming the expected sequence and deadline; child process group is aborted.
- Server sends more frames than recorded: failure class `UnexpectedFrame` at the first extra sequence.
- Server sends malformed JSON/bytes: raw mismatch is still reported; semantic diff is omitted or falls back to escaped bytes.
- Notification-only turns (zero expected server frames) are sent without waiting; server-initiated requests are handled naturally as turns because the recorded client reply starts the next turn.

**Acceptance:**

- Identical server + bundle → pass on repeated runs, regardless of wall-clock timing.
- Drift, crash, hang, and extra-frame fixture modes each produce the expected failure class at the expected sequence, within the configured deadline.
- JUnit XML is well-formed and carries the failure message; exit code is `1`, never a crash.

### UC-3 — Check protocol conformance across the version matrix (`conform`)

**Goal:** verify a server implements the MCP protocol surface for each supported revision and produce per-check, per-version results.

**Preconditions:** server command; `--protocol` selects `2025-06-18`, `2025-11-25`, `2026-07-28`, or `all` (default `all`).

**Main flow:**

1. Operator runs `mcpcheck conform --protocol all [--junit FILE] [--timeout-ms N] -- <server argv...>`.
2. For each selected protocol version and each applicable check, spawn a fresh server process (isolation: a crash or hang in one check cannot poison another).
3. Build era-appropriate requests: handshake era (`2025-06-18`, `2025-11-25`) performs `initialize` / `notifications/initialized`; modern era (`2026-07-28`) sends stateless requests carrying required `_meta` protocol/client fields.
4. Execute the check with the shared bounded transport, classify pass/fail/skip, kill/reap the child, and continue.
5. Emit summary lines and JUnit test cases grouped by version and check ID. Exit `1` if any applicable check fails, else `0`.

The 15 checks (definitions and expected outcomes are in [architecture.md](architecture.md#conformance-check-table)); E1 implements the first five applicable to `2025-11-25`, E2 completes the matrix.

**Alternatives / failures:**

- Wrong error code or result shape: fail with expected vs actual frame.
- Timeout or crash: fail that check with the deadline/exit status and stderr tail; other checks still run.
- A check is not applicable to a version: not executed and not reported as failed (for example handshake checks on `2026-07-28`).

**Acceptance:**

- The conformant mock server passes 15/15 definitions across the applicable matrix (35 executed check cases: 8 common × 3 versions + 4 handshake × 2 versions + 3 modern × 1 version).
- Each targeted bug mode fails the intended check; harness never crashes or hangs on a broken server.

### UC-4 — Fuzz tool calls from tool schemas and shrink a witness (`fuzz`)

**Goal:** find crashes, hangs, protocol violations, and malformed responses when calling declared tools with schema-driven arguments, and reduce any finding to a minimal replayable call sequence.

**Preconditions:** server command; `tools/list` is reachable after era-appropriate setup; optional `--seed`, `--cases`, `--time-box-ms`, `--replay <token>`, `--junit FILE`.

**Main flow:**

1. Discover tools by running the fixed setup preamble (handshake or modern stateless `tools/list`) in a fresh child; record tool names and `inputSchema` values. Setup is not part of the fuzz draw stream.
2. For each trial, launch a fresh child and draw a call sequence of 1..K calls from `std.tape.fresh(seed)`: each tool choice and every argument value is drawn through `std.Tape` (`pick`, `uint_span`, `int_span`, `bool`), so the draw stream fully determines the trial. The schema walker emits valid, boundary, or invalid arguments according to the declared JSON Schema subset.
3. Execute each `tools/call` in sequence with per-call deadlines; classify outcomes. Harness failures: crash/non-zero exit before clean shutdown, timeout, invalid UTF-8 or malformed JSON response, missing/mismatched `jsonrpc`/`id`, `-32603` internal error, `-32602` on arguments generated as schema-valid, or malformed tool result shape. Application-level `isError: true` results and expected validation errors (`-32602` on deliberately invalid arguments) are not harness failures.
4. On the first failure, shrink the failing draw stream with `std.tape.ShrinkCursor` (each candidate replayed in a fresh child; `record_tape` on the same failure class, `record_reject` otherwise) up to a replay-step budget.
5. Report the failing sequence, minimal draw stream, shrink statistics (accepted/steps/exhausted), and a `std.tape.replay_token` witness. `--replay <token>` reconstructs the exact draws and verifies the same failure.
6. Exit `1` if any finding was produced, `0` if the budget completed with no findings.

**Alternatives / failures:**

- Unsupported JSON Schema keywords: fall back conservatively by type, list ignored keywords in the run summary, and avoid declaring failures for trials affected by unsupported constructs.
- Shrink budget exhausted: report the best witness found plus `exhausted: true`; it is still replayable.
- Server tool list changes between runs: replay token failure reports the changed tool/schema rather than silently changing the trial.

**Acceptance:**

- Same seed + same server build + same tool list → identical trial draw sequences, identical findings, and identical witness token.
- A crash fixture is found, shrunk to a shorter/equal witness that reproduces, and reproduced identically via `--replay`.
- Conformant mock server yields no findings for a fixed budget.

### UC-5 — Emit CI reports and stable exit codes

**Goal:** make `mcpcheck` results consumable by humans and CI without parsing prose.

**Main flow:**

1. Any checking command accepts `--junit FILE`; E2 adds `--sarif FILE` (SARIF 2.1.0). Report paths are written atomically after the run completes.
2. Stable test IDs: `replay.<bundle>.<turn/seq>`, `conform.<version>.<check-id>`, `fuzz.<seed>.<finding-class>.<index>`.
3. Exit code contract for all commands: `0` = success/no findings, `1` = check failures or fuzz findings, `2` = usage, configuration, or harness I/O error.
4. Human output goes to stdout (results/summary) and stderr (diagnostics); machine reporters are deterministic except timing fields.

**Acceptance:**

- JUnit XML parses with standard XML tooling; failures include escaped expected/actual detail; counts match executed cases.
- SARIF JSON has `version: "2.1.0"`, a stable rule per failure class, and valid locations/messages.
- Exit codes are covered by CLI and integration tests.

## Out of scope (MVP)

- Streaming/HTTP/SSE/WebSocket transports, remote servers, TLS, authentication.
- Automatic secret redaction/scrubbing of recorded traffic (bundles can contain sensitive data and are documented as sensitive artifacts).
- Recording inside a client process or changing client behavior; `wrap` is a transparent stdio command proxy.
- Windows-first behavior, IDE plugins, hosted dashboards, and compatibility guarantees against future MCP revisions beyond the three pinned in `mcp.Version`.
