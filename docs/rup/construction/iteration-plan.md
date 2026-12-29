# construction-iteration-plan

Construction begins after the Elaboration gate passed on 2026-12-29 (E1 baseline complete,
all local lanes green, evidence in `docs/rup/elaboration/gate.md`). The detailed iteration
slices remain in [../elaboration/iteration-plan.md](../elaboration/iteration-plan.md); this
file records Construction execution status.

## E2 — protocol matrix, fuzzing/shrink, SARIF (Construction iteration 1)

- **Status (2026-12-29): COMPLETE.**
  - Conform: full 15-check / 35-case matrix passes on `ok` (12 + 12 + 11 cases across the
    three revisions); targeted bug modes `wrong-error` (C05), `missing-init-gate` (C10),
    `malformed-line` (C06), and `modern-bad-envelope` (C13) fail their intended checks;
    `oversize-reject` passes C07 and `slow` triggers replay `Timeout`.
  - Fuzz: `schema_gen.blood`, `shrink.blood`, `fuzz.blood`, `bt1_` replay tokens, and the
    `crash-on-schema-edge` fixture work end-to-end: `ok` is clean; the crash finding shrinks
    deterministically to a 4-draw witness token; token replay reproduces `crash` on the bug
    server and passes on `ok`; shrink-steps 0 reports `exhausted: true` with a witness.
  - Reports: `report_sarif.blood` (SARIF 2.1.0) with checked-in golden
    `tests/fixtures/sarif-golden.json`; `--sarif` wired into replay/conform/fuzz; CLI
    JUnit/SARIF writes and exit codes 0/1/2 verified (unknown subcommand, missing server,
    invalid bundle, unwritable report path).
  - Lanes: check clean; VM 90/90; native unit 101/101; full native 111/111 (10 integration
    tests); purity guard clean.
- **Change log:** C05 modern-era expectation documented (non-object `params` cannot carry
  modern `_meta`, so modern uses a missing-required-field probe); C12 applicability narrowed
  from all revisions to the handshake pair so the matrix totals 35 cases (8 common × 3 +
  4 handshake × 2 + 3 modern).

## E3 — dogfood, docs, GitHub Action (Construction iteration 2)

- **Status (2026-12-29): COMPLETE.**
  - Composite action at repository root `action.yml` + `mcpcheck/scripts/action-run.sh`:
    builds `mcpcheck` from the checked-out workspace when `mcpcheck-bin` is empty, runs
    `wrap`/`replay`/`conform`/`fuzz` with exact server argv, writes JUnit/SARIF reports,
    uploads them as artifacts, and propagates exit codes. Local helper self-test
    (`mcpcheck/scripts/action-selftest.sh`) passes for pass/fail/config paths; GitHub
    workflow `.github/workflows/mcpcheck-action-selftest.yml` exercises the action via
    `uses: ./`.
  - Dogfood: five pinned servers (`filesystem@2.6.0`, `memory@2.2.4`,
    `sequential-thinking@2.2.2`, `everything@2.5.1`, PyPI `mcp-server-git@2026.12.25`)
    exercised with fixed scripted wrap→replay, `conform --protocol all`, and bounded fuzz.
    Report: `docs/dogfood-report.md`. wrap/replay pass on all five; conform failures are
    triaged as server non-conformance against the check contract; fuzz is clean on all five
    after two harness fixes (numeric schema defaults, skipping valid notifications before a
    response) with regression tests. No open P0 harness defects.
  - Final local lanes: check clean, VM 90/90, native unit 101/101, full native 111/111
    (10 integration tests), action self-test ok, purity guard clean.
