# release-notes

## Features

- `mcpcheck wrap` records a stdio MCP session into a deterministic format-1 bundle
  (`manifest.json`, `frames.jsonl` with base64 exact wire bytes and SHA-256, `stderr.bin`).
- `mcpcheck replay --ci` replays a bundle lockstep, reports the first divergent frame with
  request preview, raw expected/actual lines and a JSON Pointer field diff, and emits JUnit
  and/or SARIF 2.1.0 reports with exit codes 0 (pass), 1 (finding), 2 (harness/config).
- `mcpcheck conform` implements the 15-check conformance table across `2025-06-18`,
  `2025-11-25`, and `2026-07-28` (35 cases for `--protocol all`) with era-correct client
  requests and modern `_meta`/result-envelope checks.
- `mcpcheck fuzz` draws tool-call sequences from tool `inputSchema` via `std.Tape`, runs
  fresh-child trials with per-call deadlines, skips valid server notifications while waiting
  for a response, classifies findings (`Crash`, `Timeout`, `MalformedResponse`,
  `InternalError`, `SchemaRejection`, `MalformedToolResult`, `ProtocolViolation`), shrinks
  the first finding with `ShrinkCursor`, and prints a reproducible `bt1_` replay token;
  `--replay <token>` reruns the witness.
- `fixtures/mock_server` provides `ok` plus targeted bug modes (`schema-drift`, `hang`,
  `crash-mid`, `extra-frame`, `exit-early`, `exit-1`, `malformed-line`, `noisy-stderr`,
  `wrong-error`, `missing-init-gate`, `modern-bad-envelope`, `crash-on-schema-edge`,
  `oversize-reject`, `slow`, `notify-before`).
- Root composite GitHub Action `action.yml` (helper `mcpcheck/scripts/action-run.sh`) builds
  `mcpcheck` from the checked-out workspace or uses `mcpcheck-bin`, runs the selected
  subcommand with exact server argv, uploads JUnit/SARIF artifacts, and propagates exit codes.
- Dogfood report `docs/dogfood-report.md`: fixed scripted wrap→replay, `conform --protocol all`,
  and bounded fuzz against five pinned open-source stdio MCP servers.

## Known issues

- `wrap` is single-threaded and line-at-a-time with a 50 ms idle drain: a server that exits
  only while `wrap` waits for the client's next input, or a response slower than the idle
  window, remains a residual limitation (deadline-bounded and reaped on every failure path).
- macOS smoke lane is authored in CI but has not been run locally; Linux x86_64 is the gate
  authority.
- Real reference servers fail several conformance checks by design/older behavior (parse-error,
  invalid-request, bad-utf8, oversized-frame, pre-init gate, duplicate initialize, and git's
  modern removed-method handling); see `docs/dogfood-report.md` for the triage table.
- Dogfood needs network access for first-time `npx`/`uvx` package fetch; servers with
  intentionally long-running tools need a generous `--timeout-ms` (e.g. `everything`'s
  10-second long-running tool).
- Bundles can contain sensitive traffic; no redaction is implemented.
- Transition deployment and user acceptance sign-off are not yet recorded (`docs/rup/transition/`).
