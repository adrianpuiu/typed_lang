# iteration-plan

## Iterations, objectives and time boxes

Lightweight RUP Elaboration for the `mcpcheck` MVP (stdio record/replay/conformance/fuzz CLI in Blood). Plan assumptions: one implementer familiar with Blood basics; Blood pinned to release `v0.0.25` and upstream packages at commit `0b6e712`; time boxes are elapsed working days and are estimates, not calendar commitments. The local analysis environment has no Clang, so every native build/integration step must run in CI or on a developer machine with Clang; local work is limited to `blood check` and `blood test --engine vm` (pure modules). The plan follows the five key use cases in [use-case-model.md](use-case-model.md), the component boundaries in [architecture.md](architecture.md), and the evidence rules in [test-plan.md](test-plan.md).

### E1 — Executable architecture baseline (first vertical slice; gate iteration)

- **Time box:** 3 working days.
- **Objective:** prove the riskiest architecture end-to-end for one handshake-era protocol revision (`2025-11-25`): record a real child-process stdio session, replay it deterministically with exact first-divergence reporting, run a small conformance suite through the same transport, and emit JUnit plus stable exit codes.
- **Scope / tasks:**
  1. Create the standalone `mcpcheck/` Blood workspace; vendor unmodified `pkg/jsonrpc`, `pkg/mcp`, and `pkg/mcp/stdio` (commit `0b6e712`); add `apps/mcpcheck/package.blood` with approved caps (`.Fs`, `.Process`, `.Stdio`, `.Env`, `.Clock`) and `fixtures/mock_server/package.blood` (caps `.Stdio`, `.Clock`, `.Env`); CLI via `@derive(cli.Command)` with `wrap`, `replay`, `conform` and manual `--` split into exact server argv.
  2. Implement pure modules: `wire.blood` (bounded framing + raw byte capture), `bundle.blood` (manifest + `frames.jsonl` + `stderr.bin` + base64 + SHA-256, atomic manifest-last write, bounded load/validation), lockstep replay state machine and failure classification, top-level/nested JSON field diff, result model, JUnit XML emitter, and five conformance check definitions (C01 `framing/single-line-json`, C02 `jsonrpc/parse-error`, C04 `jsonrpc/unknown-method`, C08 `tools/list-shape`, C09 `handshake/initialize`) with `2025-11-25` client request builders.
  3. Implement the effectful shell: `transport.blood` around `std.sys.spawn_io`/`IoChild` with piped stdio, own process group, per-turn/check deadlines, linear handle consumption (`close_exit`/`abort`), broken-pipe handling; `wrap.blood` as a single-threaded transparent proxy (read a client chunk, forward, drain a 50 ms idle window, poll the child before each blocking stdin read; raw tee; bounded shutdown; early exit recorded as an incomplete bundle — a stdin pump task is deferred to E2, see R2); `replay` lockstep runner, `--ci` human/JUnit output, first-divergence details with stderr tail; `conform` fresh-child-per-check runner for the five E1 checks.
  4. Build `fixtures/mock_server` using `pkg/mcp` + `mcp.stdio.Runner` with `ok` mode and bug modes needed by E1: `schema-drift`, `hang`, `crash-mid`, `extra-frame`, `exit-early`, `noisy-stderr`, `malformed-line`, and `exit-1` (remaining modes added in E2).
  5. Write VM unit tests for all pure modules (65 tests, green locally) and native integration tests for scenarios 1–3 and 7 in [test-plan.md](test-plan.md) (wrap→bundle→replay happy path, replay failure classes including `ExitStatusMismatch`, wrap edge paths, repeated-timeout hygiene, plus a CLI subprocess JUnit/exit-code test); add the CI workflow `.github/workflows/mcpcheck-e1.yml` (Blood `v0.0.25` + Clang) running check, VM lane, native build, native unit + integration lanes, and the capability purity guard.
- **Exit evidence (gate-closing) — produced locally on 2026-12-29 (Blood `0.0.25`, Ubuntu Clang 21.1.8), recorded in `gate.md`; CI reproduces the same lanes:**
  - `blood check apps/mcpcheck fixtures/mock_server` clean; VM unit lane 65/65 (`--skip-tag native --skip-tag integration -k mcpcheck`); native build of `mcpcheck` and `mock_server` succeeds.
  - Native unit lane 75/75; full native lane 80/80 with `MCPCHECK_BIN`/`MOCK_SERVER` set, including: wrap→bundle→replay against `ok` passes (repeatedly); `schema-drift` fails at the expected first divergent frame (`seq 4`, `tools/list id=2`) with raw expected/actual and JSON diff; `hang` → `Timeout`, `crash-mid` → `UnexpectedExit`, `extra-frame` → `UnexpectedFrame`, `exit-1` → `ExitStatusMismatch`, all within deadlines; CLI subprocess replay writes JUnit with correct counts and maps exit codes 0/1; `wrap` against `exit-early` and `hang` does not hang; a five-iteration timeout loop shows no FD growth (`/proc/self/fd`).
  - Conform E1 subset passes 5/5 on `ok` for `2025-11-25`.
  - Capability purity guard: no `.Net`/`.Ffi`/`.Unsafe`/`.Random`/`.Db`/`allow_ffi` in either package manifest.
  - Risk register updated (M1 resolved for E1, M4 verified, M5 mitigated with a documented residual, M9 narrowed to macOS).
- **Out of scope:** revisions `2025-06-18`/`2026-07-28`, the other ten conformance checks, fuzz/shrink, SARIF, real-server dogfood, GitHub Action packaging.
- **Risks attacked:** R1 (native baseline evidence), R2 (wrap concurrency/cancellation with linear `IoChild`), R3 (deterministic lockstep replay with notifications/server-initiated requests), plus basic bundle/EXIT/JUnit correctness.

### E2 — Protocol matrix, schema fuzzing, SARIF (risk-retirement iteration)

- **Time box:** 3–4 working days.
- **Objective:** complete the MVP protocol surface and deterministic fuzzing so protocol churn and schema-generation risks are retired or explicitly mitigated.
- **Scope / tasks:**
  1. Extend the MCP client driver and conform table to all 15 checks and three revisions: handshake `2025-06-18` + `2025-11-25`, modern stateless `2026-07-28` with required `_meta` and result envelope; `conform --protocol all` executes 35 cases; add E2 conformance fixtures/modes (`wrong-error`, `missing-init-gate`, `malformed-line`, `oversize-reject`, `slow`, plus targeted malformed modern responses).
  2. Implement `schema_gen.blood`: `std.Tape`-driven sequence/tool/argument draws, supported JSON Schema subset, valid/boundary/invalid modes, explicit unsupported-keyword tracking, depth/size/length caps.
  3. Implement fuzz trial execution (fresh child per trial, era setup, `tools/call` sequence, failure classification) and `shrink.blood` using `std.Tape.mark` per call span, `std.tape.ShrinkCursor.new`/`next_candidate`/`record_tape`/`record_reject`/`best`/`stats`, `std.tape.replay_token`/`decode_token`, `--replay <token>`, deterministic draw logging, bounded shrink budget. Extend mock fixture with `crash-on-schema-edge` and any missing modes.
  4. Implement `report_sarif.blood` (SARIF 2.1.0) and wire `--sarif` into replay/conform/fuzz; add golden JUnit/SARIF snapshots with duration forced to zero.
  5. Write VM tests for client driver, all check expectations/applicability, schema generator determinism/bounds, synthetic shrink, reporters; native integration tests for scenario 4 (full matrix + bug modes), scenario 5 (fuzz determinism/shrink/replay), scenario 6 (reports/exit codes), and purity guard.
- **Exit evidence:**
  - Full conform matrix (35 cases) passes on `ok` and each target bug fixture fails the intended check without harness crash/hang.
  - Fuzz fixed-seed runs are identical across repeats; `crash-on-schema-edge` is found, shrunk to an equal-or-shorter witness that reproduces, and `--replay <token>` reproduces the same failure; zero findings on `ok` for fixed budget; budget exhaustion reported honestly.
  - SARIF output validates structurally and matches golden; VM + native lanes green on CI (Linux gate, macOS smoke).
  - Risk register updated (R4, R5, R6 mitigated/retired with evidence); any residual protocol/check gaps documented.
- **Out of scope:** real open-source server dogfood, GitHub Action packaging, Windows.
- **Risks attacked:** R4 (protocol matrix/API churn), R5 (schema generator false positives/negatives), R6 (shrink/replay-token reproducibility), R7 noted as accepted residual (bundles may contain secrets).

### E3 — Real-server dogfood and GitHub Action (MVP completion)

- **Time box:** 2–3 working days.
- **Objective:** prove usefulness outside the mock fixture and ship a usable CI entry point.
- **Scope / tasks:**
  1. Write README/quickstart: build/install, `wrap` → `replay --ci` flow, `conform`, `fuzz`, report flags, exit codes, supported MCP revisions, bundle sensitivity warning, limitations (no redaction, lockstep replay assumptions, stdio-only).
  2. Add a composite GitHub Action (`action.yml` plus any helper script) that obtains/builds `mcpcheck`, runs the chosen command against a server command with `--junit`/`--sarif`, uploads artifacts, and propagates exit codes. The action contains no protocol logic.
  3. Dogfood five pinned open-source stdio MCP servers (candidate set: official reference servers `filesystem`, `memory`, `sequential-thinking`, `everything`, `git`, pinned by package version at run time) with a fixed scripted wrap→replay session, `conform --protocol all`, and a bounded fuzz run. Capture versions/commands/results in a dogfood report under `docs/`; triage each failure as harness bug, fixture issue, or server non-conformance; fix harness bugs found and add regression fixtures.
  4. Run the action in a sample workflow (can be a self-test within the spike repo) and verify JUnit/SARIF artifacts and exit-code behavior.
- **Exit evidence:**
  - Dogfood report covering all five servers with concrete results and triage; no open P0 harness defects.
  - README plus working action verified in CI; VM + native lanes still green.
  - Release notes/known issues drafted for the Construction/Transition handoff; gate/phase review decides whether to enter Construction or repeat an iteration.
- **Gate note:** E3 is the first Construction-facing iteration. If E1+E2 have already satisfied the Elaboration gate (executable baseline tested, major risks retired/mitigated), E3 runs as early Construction; otherwise it is deferred until the gate closes.

### Status, gate, and change control

| Iteration | Time box | Status as of 2026-12-28 | Elaboration gate evidence |
|---|---|---|---|
| E1 — executable architecture baseline | 3 working days | **Complete on 2026-12-29**: check clean, VM 65/65, native unit 75/75, full native 80/80 (five integration tests), binaries built, purity guard clean; evidence in `gate.md` | Both Elaboration criteria checked in `gate.md` |
| E2 — protocol matrix, fuzz/shrink, SARIF | 3–4 working days | **Complete on 2026-12-29**: 35-case matrix + targeted bug modes, schema generator, fuzz/shrink/replay token, SARIF + CLI, golden snapshot; VM 89/89, native unit 100/100, full native 110/110, purity clean | Supports "major risks retired or mitigated" |
| E3 — dogfood, action, docs | 2–3 working days | Next; E2 complete | Construction gate (ready for users) |

- **Elaboration gate status:** PASSING as of 2026-12-29 (E1). Construction continues with E2 complete (see `docs/rup/construction/iteration-plan.md`); E3 (README/action/dogfood) is next and gates Construction's "ready for users" criterion.
- **MVP definition of done:** E1–E3 complete: stdio `wrap`, deterministic `replay --ci` with JUnit, 15-check `conform` across `2025-06-18`/`2025-11-25`/`2026-07-28`, `fuzz` with shrink and replay tokens, SARIF, GitHub Action, five-server dogfood report, and green VM/native lanes.
- **Change control:** any change to protocol revisions, bundle format, failure classes, check IDs, exit codes, or capabilities must update [architecture.md](architecture.md), [test-plan.md](test-plan.md), this plan, and the risk register in [risk-list.md](../inception/risk-list.md); changes to scope or time boxes are recorded in the status table with the reason.
- **Tailoring:** RUP remains lightweight — these artifacts plus executable tests and gate evidence, no separate UML tooling. A phase regression (for example, a protocol change invalidating the turn model) is allowed and would be recorded here before resuming construction.
