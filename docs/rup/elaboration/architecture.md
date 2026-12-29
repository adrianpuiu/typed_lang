# architecture

`mcpcheck` is a standalone Blood command-line application that drives local Model Context Protocol (MCP) servers over newline-delimited JSON-RPC on stdio. It records sessions (`wrap`), replays them deterministically and reports the first divergence (`replay`), checks protocol conformance across the three MCP revisions pinned by `pkg/mcp` (`conform`), and fuzzes schema-driven tool calls with reproducible shrinking (`fuzz`).

The architecture baseline is deliberately small: one native binary, no FFI, no network, no TLS, and no changes to the upstream Blood checkout. It reuses pure protocol packages where possible and keeps all protocol logic in sans-I/O state machines so most of it can be tested on the VM engine without Clang.

## Implementation status (E1, 2026-12-29)

E1 is complete and tested on this machine (Blood `0.0.25` at `~/.blood/bin/blood`, Ubuntu Clang 21.1.8): `blood check` is clean, the VM unit lane passed 65/65 at E1 close, both binaries build natively, and the full native lane (`MCPCHECK_BIN`/`MOCK_SERVER` set) passed 80/80 including the five E1 integration tests. The capability purity guard finds no forbidden caps. `.github/workflows/mcpcheck-e1.yml` reproduces the same lanes on CI. Deviations from the original plan are recorded in R2 (single-threaded `wrap`, line-at-a-time writes with a 50 ms idle window, instead of a stdin pump task) and in `test-plan.md` (tagged lanes).

E2 protocol matrix, fuzzing/shrink, and SARIF are complete (2026-12-29, same toolchain): the conformance table has all 15 checks / 35 cases across the three revisions (modern C05 variant and handshake-only C12 recorded above); `schema_gen.blood` generates bounded valid/boundary/invalid calls from `std.Tape`; `shrink.blood` wraps `ShrinkCursor` and `bt1_` tokens; `fuzz.blood` runs fresh-child trials, classifies findings, shrinks to a witness, and replays tokens; `report_sarif.blood` emits SARIF 2.1.0 and `--sarif` is wired into replay/conform/fuzz; the mock fixture adds `crash-on-schema-edge`, `slow`, `oversize-reject`, `wrong-error`, `missing-init-gate`, and `modern-bad-envelope`. Final local lanes: VM 90/90, native unit 101/101, full native 111/111 (10 integration tests), purity guard clean; SARIF golden is checked in at `mcpcheck/tests/fixtures/sarif-golden.json`. E3 (dogfood/action) remains.

## Components

### Workspace and package layout (planned)

A separate Blood workspace lives at `mcpcheck/` under the project root (outside the Blood clone at `/tmp/opencode/blood`). It vendors unmodified copies of `pkg/jsonrpc` and `pkg/mcp` from Blood commit `0b6e712`, pinned so upstream churn cannot break the spike silently.

```text
mcpcheck/
  workspace.blood                 # members: vendor/jsonrpc, vendor/mcp, apps/mcpcheck, fixtures/mock_server
  vendor/jsonrpc/                 # unmodified copy of pkg/jsonrpc (caps: [])
  vendor/mcp/                     # unmodified copy of pkg/mcp (caps: []; deps: [jsonrpc])
  apps/mcpcheck/
    package.blood                 # name "mcpcheck", entry "mcpcheck.main", deps mcp + jsonrpc
    main.blood                    # CLI entry, subcommand dispatch, exit-code mapping
    cli.blood                     # @derive(cli.Command) argument structs/enums
    wire.blood                    # line splitting, raw wire-frame capture, framing validation
    bundle.blood                  # manifest + JSONL transcript codec, SHA-256, validation
    mcp_client.blood              # client-side request builders + response matching (handshake/modern)
    replay.blood                  # pure lockstep replay state machine + failure classification
    conform.blood                 # check table, pure expectations, runner orchestration
    schema_gen.blood              # std.Tape-driven JSON Schema argument/call-sequence generator
    shrink.blood                  # adapter from fuzz trials to std.tape.ShrinkCursor + replay token
    results.blood                 # shared result/finding model and exit-code policy
    report_junit.blood            # JUnit XML emitter (pure)
    report_sarif.blood            # SARIF 2.1.0 emitter (pure, E2)
    transport.blood               # std.sys.spawn_io / IoChild ownership, deadlines, framing reads
    wrap.blood                    # bidirectional stdio proxy + recording loop
  fixtures/mock_server/
    package.blood                 # deps mcp + mcp.stdio; caps [.Stdio, .Clock, .Env]; argv-selected bug modes
    main.blood                    # mcp.Session + mcp.stdio.Runner or raw scripted responder
  tests/fixtures/bundles/         # checked-in golden bundles (format 1)
```

Package capabilities are limited to `.Fs`, `.Process`, `.Stdio`, `.Env`, and `.Clock` — no task scheduler is requested: replay and conformance are single-threaded drivers, and the E1 `wrap` is a single-threaded idle-window forwarder (see risk R2 for the residual limitation and the planned hardening). `mcpcheck` never requests `.Net`, `.Ffi`, `.Unsafe`, `.Random`, `.Scheduler`, or `.Db`, and does not set `allow_ffi`. `std.Tape` seeds come from CLI arguments, not an OS random source. The mock fixture requests `.Stdio`, `.Clock` (the `hang` mode sleeps), and `.Env` (it reads its mode from argv).

### Component responsibilities

| Component | Purity | Responsibility | Existing Blood APIs used |
|---|---|---|---|
| CLI front end (`cli.blood`, `main.blood`) | Effectful shell | Split argv at the first literal `--` into mcpcheck options and exact server argv; parse options with `@derive(cli.Command)` and `cli.parse<T>`; report usage via `cli.report`; map results to exit codes `0/1/2`. | `cli.Command`, `cli.parse`, `cli.report`, `std.os.args`, `std.sys.Stdio` |
| Wire framing (`wire.blood`) | Pure | Accumulate stdout bytes, preserve exact wire lines (including terminator) for bundling/diffing, validate newline-delimited JSON with a bounded line cap, flag overlong lines and non-JSON/UTF-8 garbage. | `mcp.LineFramer`, `mcp.DEFAULT_MAX_MESSAGE_BYTES`, `std.bytes.Bytes` |
| Child transport (`transport.blood`) | Effectful shell | Own the linear `std.sys.IoChild`; launch with piped stdio and process group; write frames; read stdout/stderr with explicit deadlines; close stdin; wait/reap/abort on every path; never leak a child. | `std.sys.command`, `std.sys.arg`, `std.sys.in_dir`, `std.sys.Command`, `std.sys.SpawnOptions.piped()`, `std.sys.spawn_io`, `std.sys.IoChild` (`write_all`, `read_stdout_within`, `read_stderr_within`, `wait_within`, `try_wait`, `close_stdin`, `close_exit`, `abort`) |
| Bundle codec (`bundle.blood`) | Pure encode/decode; Fs shell | Serialize/validate bundle directory (`manifest.json`, `frames.jsonl`, `stderr.bin`); exact raw bytes as base64; SHA-256 checksum; bounded reads; atomic manifest-last writes. | `std.json` (`Value.parse`, `Writer`, derive), `std.enc.base64_str` / `base64_decode_vec(..., .Standard)`, `std.crypto.Sha256`, `std.sys.Fs.write_atomic`, `std.sys.Fs.read_regular_bounded` |
| MCP client driver (`mcp_client.blood`) | Pure | Build era-appropriate requests for `conform`/`fuzz`; perform handshake for `2025-06-18`/`2025-11-25`; attach required modern `_meta` for `2026-07-28`; correlate responses; decode JSON-RPC errors. Replay does not need this driver because it sends recorded raw frames. | `pkg/jsonrpc` (`Client` sans-I/O, request/response parsing helpers, error constants), `pkg/mcp` (`Version`, `Version.era`, `Version.to_str`, `ERROR_UNSUPPORTED_PROTOCOL_VERSION`, `JsonObject` validation, schema/value helpers) |
| Replay engine (`replay.blood`) | Pure state machine + shell | Group transcript into lockstep turns; feed server frames as they arrive; compare raw bytes exactly; classify missing/extra/mismatch/timeout/early-exit; surface first divergence. | `std.json.Value` for semantic diff, `std.json.Writer` |
| Conformance runner (`conform.blood`) | Pure check definitions + shell orchestration | Define the 15 checks and applicability matrix; run each applicable check in a fresh child; emit one result per executed check case. | `mcp_client`, `transport`, `wire`, `jsonrpc` error constants |
| Schema fuzz generator (`schema_gen.blood`) | Pure | Walk `inputSchema` JSON values; draw call sequences and arguments from `std.Tape`; emit valid, boundary, and deliberately invalid argument objects; report unsupported keywords. | `std.Tape` (`pick`, `uint_span`, `int_span`, `bool`), `std.json.Value`, `std.json.Writer` |
| Shrinker adapter (`shrink.blood`) | Pure reducer + shell replays | Encode a trial as a `std.Tape` draw stream with marked call spans; drive `ShrinkCursor` over fresh-child replays; produce best witness, stats, and replay token. | `std.Tape.mark`, `std.tape.ShrinkCursor` (`new`, `next_candidate`, `record_tape`, `record_reject`, `best`, `stats`), `std.tape.replay_token`, `std.tape.decode_token`, `std.Tape.replaying_strict` |
| Reporters (`results.blood`, `report_junit.blood`, `report_sarif.blood`) | Pure | Shared result model; human summary; JUnit XML; SARIF 2.1.0 (E2); stable IDs, XML/JSON escaping, deterministic ordering, bounded failure text. | `std.json.Writer`, `std.bytes.Bytes`, `std.sys.Fs.write_atomic` |
| Wrap proxy (`wrap.blood`) | Effectful shell | Single-threaded transparent stdin/stdout forwarder: poll that the child is alive, read client stdin, write **one complete client line at a time**, then drain and forward child frames for a 50 ms idle window before the next line (so a piped bulk-input session still records real wire interleaving); raw tee into the recorder; trailing line without terminator is sent at EOF; bounded shutdown; early server exit is recorded as an incomplete bundle. | `std.sys.Stdio.read_in`, `std.sys.Stdio.write_out_no_sigpipe`, `IoChild` (`write_all`, `read_stdout_within`, `close_stdin`, `wait_within`, `close_exit`, `abort`) |
| Mock server fixture (`fixtures/mock_server`) | Native test fixture | Known-conformant server plus env-selected bug modes for replay/conform/fuzz integration tests. | `mcp.Session`, `mcp.Catalog`, `mcp.Tool`, `mcp.stdio.Runner` (or raw line responder for malformed output) |

### Reuse boundaries

- `pkg/mcp` is a **server** core: `mcp.Session` consumes client requests and emits typed `Event`s/`Outbound` frames. `mcpcheck` is a **client** of servers under test, so it does not misuse `mcp.Session` as a client. It reuses `pkg/mcp` data types/constants/version table and pure framing/JSON validation, and builds client behavior over `pkg/jsonrpc`.
- `pkg/jsonrpc.Client` is transport-independent and sans-I/O; it tracks pending IDs and produces/consumes JSON-RPC payloads, but the caller owns framing, deadlines, and child processes. `jsonrpc.Client` numeric IDs are limited to `i64`; fuzz/conform requests use small monotonic `i64` IDs. Replay bypasses ID synthesis and resends the recorded client bytes verbatim.
- `pkg/mcp/stdio` is the server-side stdio runner used by the mock fixture, not by the mcpcheck client/transport.
- `pkg/diff` is **not** used in the baseline: it declares C FFI symbols (`ffi: Ffi { symbols: ["blood_diff_*", ...] }`), which would break the zero-FFI, single-binary constraint. First-divergence reporting uses raw bytes plus a Blood-native top-level/nested JSON field diff (`std.json.Value`).
- `pkg/grammar` is **not** used for fuzzing: it is a constrained-decoding grammar matcher that compiles token vocabularies/grammar artifacts, not a JSON Schema data generator. Schema-driven generation is a small walker over `std.json.Value` using `std.Tape`; grammar validation can be evaluated later without changing the fuzz protocol.
- `pkg/verify` is not a dependency; the fuzz shrinker uses `std.tape.ShrinkCursor` and `std.tape.replay_token` directly to avoid pulling in the larger model-checking framework.

### Runtime flow

```text
argv ──► cli split at "--" ──► subcommand runner
                                  │
              ┌───────────────────┼────────────────────┐
              ▼                   ▼                    ▼
          wrap shell         replay shell         conform/fuzz shell
     (wrap.blood)          (replay.blood)       (conform/schema_gen/shrink)
              │                   │                    │
              └──────────► transport.blood ◄──────────┘
                       std.sys.IoChild (pipes)
                              │
                   wire.blood framing + raw bytes
                              │
              ┌───────────────┼────────────────────┐
              ▼               ▼                    ▼
        bundle.blood    replay state machine   mcp_client driver
              │               │                    │
              └───────────────┴────────────────────┘
                              ▼
                   results.blood ──► human / JUnit / SARIF
                              ▼
                       exit code 0 / 1 / 2
```

### Bundle format (format version 1)

A bundle is a directory written by `wrap` and consumed by `replay`:

- **`manifest.json`** — `{ "format": 1, "tool": "mcpcheck", "tool_version": "0.1.0", "created_unix": <int>, "server": { "argv": [...], "cwd": "...", "protocol_version": <string|null> }, "frame_count": <u64>, "transcript_sha256": "<hex>", "stderr_bytes": <u64>, "exit": { "kind": "code|signal|unknown|not_reaped", "value": <u64> }, "incomplete": <bool> }`. `protocol_version` is derived on a best-effort basis from recorded `initialize` / modern `_meta`; it is metadata, not a parsing requirement. `created_unix`, `cwd`, and `exit` are not compared against server output frames. Environment-variable values are never recorded; `argv` and `cwd` are.
- **`frames.jsonl`** — one compact JSON object per wire-frame event: `{ "seq": 0, "dir": "c2s"|"s2c", "offset_ns": <u64>, "bytes_b64": "<base64 of exact wire bytes incl. line terminator>", "overlong": <bool>, "sha256": "<hex>" }`. `offset_ns` is relative monotonic timing for human debugging and is never compared. Base64 plus raw length makes non-UTF-8 bytes and CRLF/LF distinctions lossless. Frame order and direction are the replay contract.
- **`stderr.bin`** — raw captured server stderr bytes (bounded by the configured capture policy; the report includes at most a fixed tail). Not compared on replay by default.

Writes happen in order `frames.jsonl`, `stderr.bin`, then `manifest.json` atomically via `std.sys.Fs.write_atomic`; a reader treats a missing/invalid manifest as an incomplete bundle. On load, the codec validates format version, size bounds (default 64 MiB total configurable via `--max-bundle-bytes`), JSONL shape, sequence monotonicity, and SHA-256 of `frames.jsonl`. Any failure is a harness/configuration error (exit `2`). Bundle contents may include sensitive server data; this is documented in the README and CLI help.

### Lockstep replay semantics

The recorded transcript is grouped after recording (or at load time) into turns:

```text
(optional prelude: leading s2c frames before any c2s frame)
turn i = [ one c2s frame, the contiguous block of s2c frames recorded before the next c2s frame ]
```

Example recorded transcript:

```text
c2s initialize            ──► s2c response id=1           (turn 0)
c2s notifications/initialized ──► (no s2c)                (turn 1)
c2s tools/list            ──► s2c response id=2           (turn 2)
c2s tools/call id=3       ──► s2c notifications/progress, s2c response id=3  (turn 3)
```

Replay procedure:

1. Spawn child; set a per-turn deadline from `--timeout-ms` (default `5000`).
2. If a prelude exists, read and compare its expected s2c frames before sending anything (catches server startup banners).
3. For each turn: write the recorded `c2s` bytes verbatim. If the turn has `N` expected `s2c` frames, read frames until `N` complete lines arrive, comparing each byte-for-byte as soon as it is framed. If `N == 0`, do not wait.
4. A line that does not match, an overlong line, a crash before the expected bytes, or no complete line by the deadline classifies the failure at the exact first divergent sequence. Stop at the first divergence.
5. After the last turn: close child stdin, wait up to the shutdown deadline for exit, drain stdout to EOF, compare any trailing s2c frames (any extra is `UnexpectedFrame`), compare recorded exit status if the manifest recorded one, and report.

Because ordering is enforced by turn boundaries rather than wall-clock time, async progress notifications and server-initiated requests are deterministic: a server request is the last s2c frame of a turn, and the client's recorded reply is the next c2s turn. The limitation is deliberate: replay does not synthesize client answers that were never recorded, and a server whose response ordering depends on real timing must be recorded/serialized in the same turn structure.

**Comparison policy for E1:** exact raw-byte equality for expected server frames. No implicit normalization (no whitespace, key-order, timestamp, or ID rewriting). If a real fixture later needs volatility handling, it must be an explicit per-bundle/profile rule declared in the manifest and shown in the failure report; silent normalization is rejected.

**Failure classes and first-divergence report:** `FrameMismatch { seq, expected_bytes, actual_bytes, json_diff }`, `Timeout { turn, expected_seq, deadline_ms }`, `UnexpectedExit { turn, expected_seq, exit, stderr_tail }`, `UnexpectedFrame { seq, bytes }`, `ExitStatusMismatch { expected, actual }`, `MalformedBundle { reason }`. Human output and JUnit failure text include the originating client request preview (method/id parsed when possible), expected vs actual raw lines, top-level JSON field diff when both sides parse (recursive for objects/arrays with a depth cap, JSON Pointer paths), and bounded stderr tail (default 8 KiB).

### Conformance check table

Fifteen check definitions, with applicability by MCP revision. Fresh process per executed check; request shapes use the era rules below. Expected error codes are JSON-RPC codes (`jsonrpc.ERR_*`) and the MCP unsupported-version code (`-32022`).

| # | Check ID | Versions | Expectation |
|---|---|---|---|
| C01 | `framing/single-line-json` | all | Valid session request (`tools/list`) yields stdout lines that are each one valid UTF-8 JSON object, `jsonrpc == "2.0"`, response `id` matches the request id, no stray stdout lines/banners. |
| C02 | `jsonrpc/parse-error` | all | Sending malformed JSON line `{` yields error `-32700`. |
| C03 | `jsonrpc/invalid-request` | all | Request with `"id": null` yields `-32600`; a JSON-RPC batch array also yields `-32600` (batching removed from this MCP surface). |
| C04 | `jsonrpc/unknown-method` | all | Valid request with method `mcpcheck/unknown` yields `-32601`. |
| C05 | `jsonrpc/invalid-params` | all | `tools/call` with invalid params yields `-32602` (handshake era: non-object `params` such as `[]`; modern era: a params object missing the required `name`, since a non-object `params` cannot carry the modern `_meta` member). |
| C06 | `encoding/bad-utf8` | all | Raw line containing invalid UTF-8 inside a JSON string yields `-32700`; a subsequent valid request succeeds (server remains alive). |
| C07 | `limits/oversized-frame` | all | A line exceeding the default 4 MiB cap (`mcp.DEFAULT_MAX_MESSAGE_BYTES = 4_194_304`) yields `-32600` within the deadline, with bounded memory and server still answering after resync. Harness `--max-frame-bytes` only changes test construction tolerance, not this check's default contract. |
| C08 | `tools/list-shape` | all | `tools/list` succeeds with a result object containing `tools` array; each entry has a unique non-empty string `name` and an object `inputSchema` with `"type": "object"`. Empty `tools` is allowed. |
| C09 | `handshake/initialize` | 2025-06-18, 2025-11-25 | `initialize` with complete params (`protocolVersion`, `capabilities`, `clientInfo`) returns result with `protocolVersion` equal to the requested version, an object `capabilities`, and an object `serverInfo`. |
| C10 | `handshake/pre-init-gate` | 2025-06-18, 2025-11-25 | Before `initialize`, `tools/list` returns `-32600` (not a success result). |
| C11 | `handshake/ready-and-duplicate` | 2025-06-18, 2025-11-25 | After `initialize` and `notifications/initialized`, `ping` succeeds with an object result; a second `initialize` returns `-32600`. |
| C12 | `tools/call-unknown` | 2025-06-18, 2025-11-25 | After era setup, `tools/call` with a name not in `tools/list` returns `-32602`; a following `tools/list` succeeds. |
| C13 | `modern/stateless-discover` | 2026-07-28 | With no prior `initialize`, `server/discover` carrying required modern `_meta` fields succeeds; result has `"resultType":"complete"` and `_meta["io.modelcontextprotocol/serverInfo"]`; removed methods `initialize` and `ping` return `-32601`. |
| C14 | `modern/unsupported-version` | 2026-07-28 | Modern-framed request with `_meta["io.modelcontextprotocol/protocolVersion"]` set to `"2025-11-25"` (or an unknown revision) returns `-32022` with `data.requested` matching and `data.supported` containing `"2026-07-28"`. |
| C15 | `modern/meta-validation` | 2026-07-28 | Modern request missing `_meta["io.modelcontextprotocol/clientCapabilities"]` returns `-32602`; with complete `_meta`, `tools/list` succeeds with `"resultType":"complete"`, `_meta["io.modelcontextprotocol/serverInfo"]`, and cacheable envelope fields `ttlMs` and `cacheScope`. |

Era request construction (client driver):

- **Handshake era (`2025-06-18`, `2025-11-25`):** send `initialize` with `protocolVersion` set to the selected version, `capabilities: {}`, and `clientInfo: { name: "mcpcheck", version: "<mcpcheck version>" }`; wait for the result; send `notifications/initialized`; then issue check requests. Server `2025-11-25` responses omit unreadable `id` on certain errors, so error checks accept `id` absent/null where JSON-RPC permits.
- **Modern era (`2026-07-28`):** stateless; every request carries `params._meta["io.modelcontextprotocol/protocolVersion"] = "2026-07-28"` and `params._meta["io.modelcontextprotocol/clientCapabilities"] = {}` (plus optional `clientInfo`), matching `pkg/mcp`'s documented `RequestMetadata` parsing. Removed methods (`initialize`, `ping`, `logging/setLevel`) are expected to return `-32601`; results are expected to include `resultType` and serverInfo meta.
- Version strings and eras come from `mcp.Version` (`V2025_06_18`, `V2025_11_25`, `V2026_07_28`; `Version.to_str`, `Version.parse`, `Version.era`, `Version.latest`, `Version.latest_handshake`) rather than string literals scattered through the code.

Conform executes 35 cases on `all`: 8 common × 3 versions + 4 handshake × 2 versions + 3 modern × 1 version. E1 implements five checks applicable to `2025-11-25`: C01, C02, C04, C08, C09.

### Fuzz and shrink design

- **Setup preamble (not drawn):** fresh child; era setup (`initialize` + `notifications/initialized` or nothing modern); `tools/list`; parse each tool's `name` and `inputSchema` (`std.json.Value`). If setup fails or returns malformed output, fuzz fails with a harness/session error (exit `1` as a finding if server misbehaves, `2` if configuration/bundle issue).
- **Draw stream:** a trial is fully determined by a flat `Vec<u64>` on a `std.Tape`. Draw order: sequence length (1..K, K default 4), then for each call: tool index (`pick(tools.len)`), argument-generation mode (valid/boundary/invalid), then recursive schema draws. Mark each call's draw span with `Tape.mark(len_slot, start)` so the shrinker can delete whole calls in one candidate.
- **Schema walker (E2 subset):** `type` (`object`, `array`, `string`, `number`, `integer`, `boolean`, `null`), `properties`, `required`, `enum`, `const`, `items`, `minItems`/`maxItems`, `minLength`/`maxLength`, `minimum`/`maximum`, `default`, and a bounded `anyOf`/`oneOf` choice. Keyword limits are enforced: max depth 8, max container length 16, max generated string length 256 bytes, max total JSON size 64 KiB. Unsupported keywords are recorded per tool and listed in the run summary; trials influenced by unsupported keywords do not produce schema-rejection findings.
- **Argument phases:** valid draws satisfy required properties and declared constraints; boundary draws pick extremes (empty/min/max, enum edges, missing optional fields); invalid draws omit a required field, use a wrong type, or add unexpected fields to exercise error paths. For invalid draws, JSON-RPC `-32602` and `isError: true` results are expected and not findings; crashes/hangs/protocol violations remain findings.
- **Trial execution and failure detection:** fresh child per trial; fixed setup; send each drawn `tools/call` in order with deadline. Finding classes: `Crash` (non-zero/signal exit or EOF before end), `Timeout`, `MalformedResponse` (invalid UTF-8/JSON, wrong `jsonrpc`, missing/mismatched `id`, non-object response), `InternalError` (`-32603`), `SchemaRejection` (`-32602` on a schema-valid draw without unsupported-keyword fallback), `MalformedToolResult` (non-object `result`, or success result lacking both `content` array and `structuredContent` object). Application `isError: true` and expected validation errors are not findings.
- **Shrinking:** on first finding, keep the failing `std.Tape` (with spans) and classify the failure class. Drive `ShrinkCursor.new(failing_tape, max_steps)` (default `max_steps = 256`): loop `next_candidate`; replay candidate draws in a fresh child using `Tape.replaying_strict`-style semantics; if the same failure class occurs, call `record_tape(move candidate_tape)`; otherwise `record_reject`. Stop when `next_candidate` returns `.None`; record `stats()` (`steps`, `accepted`, `exhausted`) and clone `best().draws`.
- **Witness:** emit `std.tape.replay_token(name, seed, draws)` using a fixed name prefix (`mcpcheck.fuzz`) and the original seed; `--replay <token>` decodes with `std.tape.decode_token`, rebuilds the call sequence from those draws, and runs it once under the same setup, reporting whether the same failure class reproduces. Tokens/users are not trusted for unbounded memory: draw counts are bounded by the same caps.
- **Determinism:** no OS randomness, wall-clock decisions, or hash-map iteration in draw order; tools are indexed in `tools/list` order. Same seed/server → same draws.

### Report and exit-code model

`results.blood` defines a flat result type: `{ suite, id, protocol_version, status (pass/fail/skip), duration_ms, message, details, failure_class, artifacts }` plus a run summary. Renderers are pure functions over a slice of results and the summary:

- **Human:** concise per-check lines; on failures, the first-divergence block (seq, turn, method/id, raw expected/actual, JSON field diff, stderr tail). Diagnostics/usage go to stderr.
- **JUnit XML (E1):** one `<testsuite>` per command run or per version for conform; `<testcase classname="mcpcheck.<suite>" name="<id>">`; `<failure message="...">` with escaped detail; `<skipped/>` for not-applicable cases are omitted rather than emitted as skipped checks (only explicit skips appear). Escape `& < > " '` and strip/replace XML-invalid control bytes. Summary attributes `tests`, `failures`, `skipped`, `time` computed from results.
- **SARIF 2.1.0 (E2):** one `run` with tool driver `mcpcheck` and version; rule per failure class (`replay/frame-mismatch`, `replay/timeout`, `replay/unexpected-exit`, `replay/unexpected-frame`, `replay/exit-status-mismatch`, `conform/check-failed`, `fuzz/crash`, `fuzz/timeout`, `fuzz/protocol-violation`, `fuzz/schema-rejection`); each result has `ruleId`, `level` (`error`/`warning`), `message.text`, optional `locations` pointing at bundle/check artifact, and `properties` (`protocolVersion`, `bundle`, `seq`/check ID/seed). Built with `std.json.Writer` or `std.Json` derives.
- **Exit codes:** `0` all checks pass/no findings; `1` at least one check failed or fuzz finding; `2` usage/config/bundle/harness I/O error. Report writing happens before process exit; if writing `--junit`/`--sarif` fails, exit `2`.

## Key decisions

| ID | Decision | Rationale | Alternatives rejected |
|---|---|---|---|
| K1 | New standalone Blood workspace at `mcpcheck/` vendoring unmodified `pkg/jsonrpc` + `pkg/mcp` from commit `0b6e712`; pinned Blood `v0.0.25` for the spike. | Satisfies no-invasive-change constraint; records exact upstream baseline; isolates from upstream churn. | Adding `apps/mcpcheck` inside the Blood repo (invasive, touches CI/workspace); depending on a moving upstream checkout. |
| K2 | MVP transport is newline-delimited JSON-RPC over child stdio only. | Covers local MCP servers in any language and matches `pkg/mcp/stdio` framing; no TLS/auth/network scope. | HTTP/SSE/WebSocket transports, remote proxy, TLS. |
| K3 | Client behavior is built over `pkg/jsonrpc` plus `pkg/mcp` constants/types; `pkg/mcp.Session` is not used as a client. | `Session` is server-side; reusing pure codecs/version table avoids inventing protocol strings while keeping the client small. | Waiting for an upstream MCP client package; reimplementing JSON-RPC codecs. |
| K4 | Deterministic replay uses lockstep turn boundaries and exact raw-byte comparison, stopping at first divergence; timestamps/timing never participate. | Removes scheduling/wall-clock flakiness, gives actionable first-difference evidence, and preserves async notifications in recorded order. | Free-running async replay with wall-clock waits; JSON-normalized comparison that hides real wire drift. |
| K5 | Bundle = JSONL events with base64 exact wire bytes + separate stderr + manifest with SHA-256; manifest written last; no env values recorded. | Lossless for arbitrary bytes/CRLF/invalid UTF-8; streaming-friendly JSONL; corruption detectable; avoids leaking environment secrets. Bundle may still contain payload secrets, documented. | Raw capture file without metadata/index; JSON-only storage losing invalid bytes; recording full environment. |
| K6 | Pure state machines/reporters/generators are separated from the effectful shell; only the shell touches `IoChild`, `Fs`, `Stdio`, `Clock`. | Most logic runs in `blood test --engine vm` (only lane available without Clang) and drives deterministic in-memory tests; native surface stays small. | Embedding I/O in every module, making VM testing impossible and native tests mandatory everywhere. |
| K7 | Fuzz trials are flat `std.Tape` draw streams shrunk with `std.tape.ShrinkCursor`; replay tokens use `std.tape.replay_token`. | Reuses built-in deterministic choice/witness machinery; witnesses reproduce exactly and share a known token format. | Custom RNG + hand-written shrinker; storing random seed only (no shrink/replay precision). |
| K8 | Baseline uses zero FFI and avoids `pkg/diff`; JSON diffs are Blood-native. | Keeps single native binary with no C source/symbol requirements and capability list minimal; `pkg/diff` needs FFI symbols. | Depending on `pkg/diff.format_unified` for pretty diffs. |
| K9 | Replay runs one child per bundle; conformance runs a fresh child per check case; fuzz runs a fresh child per trial/candidate replay. | Isolation: crashes/hangs/state leaks stay confined; conform check ordering cannot contaminate results; shrink predicate is clean. | One long-lived child shared across checks/trials (faster but flaky and order-dependent). |
| K10 | Reports: JUnit in E1, SARIF 2.1.0 in E2; stable IDs; strict exit code contract `0/1/2`. | JUnit is the minimum CI gate; SARIF adds code-scanning integration; stable contract enables scripting/tests. | Human-only output; ad hoc JSON. |
| K11 | Minimal capabilities: package uses `.Fs`, `.Process`, `.Stdio`, `.Env`, `.Clock`; no `.Net`, `.Ffi`, `.Unsafe`, `.Random`, `.Scheduler`, `.Db`; no shell by default (exact argv). | Small attack/maintenance surface; deterministic fuzz; no accidental shell injection; no network exfiltration path in the tool itself. | Shell-string commands, random seeding from OS entropy, network listeners, a scheduler-dependent stdin pump. |
| K12 | Protocol revisions pinned to `mcp.Version` table: `2025-06-18`, `2025-11-25` (handshake), `2026-07-28` (modern). Replay is revision-agnostic (raw recorded frames); conform/fuzz are era-aware. | Matches the reference server core's supported matrix; replay works on any recorded revision; conform/fuzz encode era semantics explicitly. | Supporting arbitrary revision strings; assuming only handshake era. E1 targets `2025-11-25` only to prove the baseline; E2 adds the full matrix. |

## Non-functional targets

| Area | Target | How verified |
|---|---|---|
| Determinism | Same bundle + unchanged server → identical pass/fail and first-divergence sequence on every run; same fuzz seed + server + tool list → identical draws, findings, and witness token; report test IDs/order stable (only timing fields may vary). | Repeat-run native integration tests; VM unit tests for state machines/reporters with fixed inputs; fuzz seed replay tests. |
| Bounded execution | Every child read/wait has an explicit deadline: default `5000 ms` per turn/check/trial (`--timeout-ms`), bounded shutdown; a silent server never hangs mcpcheck; timeout aborts the child process group and reports `Timeout`. `wrap` has no forced session wall-clock limit while interactive, but shutdown and early-exit paths are bounded. | Native integration tests against `hang`/`slow` fixtures with generous CI guard timeouts; VM tests for deadline arithmetic in the replay state machine. |
| Frame/memory bounds | Default inbound frame cap `4 MiB` (`mcp.DEFAULT_MAX_MESSAGE_BYTES`), configurable for tests; overlong frames flagged/recorded, not buffered without bound; bundle load bounded (default 64 MiB via `--max-bundle-bytes`); generated fuzz values bounded (depth 8, containers ≤ 16, strings ≤ 256 bytes, JSON ≤ 64 KiB); failure snippets/tails capped (8 KiB default). | Unit tests for caps and rejection; conform C07; bundle corruption/oversize tests; fuzz generator bound tests. |
| Startup/overhead | Single native binary, no runtime dependency beyond the server's own runtime; replay engine processing overhead target ≤ 10 ms per turn and wrap forwarding adds ≤ 10 ms median latency on CI Linux, excluding child/server processing. These are targets to measure in E1, not yet verified. | Native overhead smoke test with no-op/fast mock server; record result in E1 evidence; revisit if failing. |
| Portability | POSIX first: Linux x86_64 (primary CI gate) and macOS arm64. Three MCP revisions as pinned. Windows deferred until after E3 (IoChild supports Windows, but process-group/abort semantics differ). | CI matrix builds/tests on Linux and macOS; platform-gated tests where needed. |
| Security/privacy | No network, TLS, FFI, unsafe, or shell interpolation; server output treated as untrusted (bounded framing, strict JSON/UTF-8 parsing, no executing server strings); manifest omits environment values; bundle sensitivity warning in help/README; no secret redaction claimed in MVP. | Package manifest caps review; code review checklist; grep/CI check that caps/deps contain none of `.Net/.Ffi/.Unsafe/.Random/.Db` and no `allow_ffi`; tests confirming env values absent from manifest. |
| Reliability/resource hygiene | Linear `IoChild` is consumed on every path (`close_exit` or `abort`); no zombies/file-descriptor leaks across repeated timeouts/crashes; broken pipe is treated as server exit, not a harness crash. | Native integration tests for crash, early exit, timeout, early-exit wrap; repeat-loop hygiene test on Linux/macOS comparing open FD counts where available. |
| Usability | One failure block answers: which frame, which request, expected vs actual, and stderr tail; valid JUnit/SARIF; `--help` generated through cli derive; stable exit codes. | Golden report tests with duration 0; native end-to-end CLI tests checking exit codes and report files. |

## Architecture risks and retirement plan

| Risk | Impact | Retirement / mitigation | Status |
|---|---|---|---|
| R1: No Clang in the local environment; `blood test --engine vm` refuses host effects (`spawn_io` requires native execution). | E1 architecture baseline cannot be run/tested locally; Elaboration gate cannot honestly pass yet. | Keep core pure and VM-tested; run native build + integration tests in CI (or a machine with Clang) pinned to Blood `v0.0.25`; record E1 evidence before checking gate criteria. | Open (blocked on native toolchain) |
| R2: `wrap` combines blocking parent-stdin reads and a linear `IoChild` when the server exits first. | Hang or leaked child on early server exit. | E1 `wrap` is single-threaded: it polls the child before each blocking stdin read, writes client lines one at a time, and drains a 50 ms idle window after each, so the `exit-early` and `hang` fixtures are bounded and recorded correctly (native tests pass, including no-FD-growth). Residuals: a server that exits only while `wrap` is blocked waiting for the client's *next* input is noticed on the next client write or EOF, and a response slower than the idle window can still be recorded after later client lines; E2 hardens this with a stdin pump or readiness polling. `IoChild.abort` bounds every failure path. | Mitigated for E1 with native evidence; residuals documented (revisit in E2) |
| R3: Replay interleaving with async notifications / server-initiated requests. | False mismatches or deadlock. | Lockstep turn grouping defined from transcript; zero-frame turns sent without waiting; precise Timeout/UnexpectedFrame classes; fixtures with progress/notification frames; documented limitation for unrecorded client answers. | Mitigated in design; verify in E1/E2 |
| R4: Protocol churn (three revisions, modern stateless `_meta`/envelope) and pre-alpha `pkg/mcp` API changes. | Conformance checks drift or vendored code breaks on update. | Pin `mcp.Version` table and commit `0b6e712`; E2 completes matrix behind check table; replay is raw-frame/era-agnostic; vendor updates are deliberate with test runs. | Mitigated in design; verify in E2 |
| R5: JSON Schema fuzz generator gaps cause false positives/negatives. | Noisy findings or missed bugs. | Conservative keyword subset, explicit fallback tracking, valid/boundary/invalid phases with phase-aware expectations, deterministic seeds, fresh-child replays, shrink reproduction. | Open until E2 |
| R6: `std.Tape` / `ShrinkCursor` drift and span semantics. | Witness shrink fails to reduce or replay drifts. | Use `Tape.mark` per call span; always replay candidates in fresh children; `record_tape`/`record_reject` per documented API; VM synthetic shrink tests + native crash fixture; retain exact draws + token. | Open until E2 |
| R7: Bundles may contain secrets or PII. | Accidental leak when committed/uploaded. | No env values recorded; README/CLI warning that bundles are sensitive; manifest/help guidance to store as CI artifacts carefully; redaction explicitly out of MVP (future explicit rule profile). | Accepted residual risk |
| R8: `pkg/diff` needs FFI and `pkg/grammar` is a constrained-decoding matcher, not a schema data generator. | Wrong dependency drags FFI or fails to generate arguments. | Excluded from baseline: Blood-native JSON diff; custom `std.Tape` schema walker; revisit only with a concrete need. | Resolved by decision K8 / fuzz design |

The detailed test evidence required to close R1–R6 is in [test-plan.md](test-plan.md); iteration slices and gate criteria are in [iteration-plan.md](iteration-plan.md).
