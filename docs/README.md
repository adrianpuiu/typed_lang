# Documentation map

This repository keeps engineering evidence alongside code under the lightweight RUP process.

## Project & component docs

| Document | Purpose |
|---|---|
| [../README.md](../README.md) | Repository landing page, quick start, action usage, security summary |
| [../mcpcheck/README.md](../mcpcheck/README.md) | `mcpcheck` CLI reference, bundle format, exit codes, limitations |
| [dogfood-report.md](dogfood-report.md) | E3 results for five pinned open-source MCP servers and harness/server triage |
| [blood-deep-dive.md](blood-deep-dive.md) | Blood `anomalyco/blood` strengths/weaknesses analysis (snapshot `0b6e712`, `v0.0.25`) |
| [../CONTRIBUTING.md](../CONTRIBUTING.md) | Development setup, required test lanes, change control |
| [../SECURITY.md](../SECURITY.md) | Threat model summary, capability list, bundle sensitivity, reporting |

## RUP artifacts (`docs/rup/`)

| Phase | Status | Entry points |
|---|---|---|
| Inception | complete | [vision.md](rup/inception/vision.md), [business-case.md](rup/inception/business-case.md), [risk-list.md](rup/inception/risk-list.md), [gate.md](rup/inception/gate.md) |
| Elaboration | **gate PASS** | [use-case-model.md](rup/elaboration/use-case-model.md), [architecture.md](rup/elaboration/architecture.md), [test-plan.md](rup/elaboration/test-plan.md), [iteration-plan.md](rup/elaboration/iteration-plan.md), [gate.md](rup/elaboration/gate.md) |
| Construction | **gate PASS** | [iteration-plan.md](rup/construction/iteration-plan.md), [release-notes.md](rup/construction/release-notes.md), [gate.md](rup/construction/gate.md) |
| Transition | pending deployment/acceptance | [deployment-plan.md](rup/transition/deployment-plan.md), [gate.md](rup/transition/gate.md) |

## Current evidence (2026-12-29)

- Blood `0.0.25`, Ubuntu Clang 21.1.8, Linux x86_64.
- `blood check apps/mcpcheck fixtures/mock_server` → clean.
- VM unit lane: 90/90 passed.
- Native unit lane: 101/101 passed.
- Full native lane (`MCPCHECK_BIN`/`MOCK_SERVER` set): 111/111 passed (10 integration tests).
- Action helper self-test: ok; SARIF golden snapshot checked in.
- Capability purity guard: no `.Net`/`.Ffi`/`.Unsafe`/`.Random`/`.Db`/`allow_ffi`.
- CI workflows: `.github/workflows/mcpcheck-e1.yml` (Linux gate + macOS smoke) and
  `.github/workflows/mcpcheck-action-selftest.yml` (composite action via `uses: ./`).

## Change control

Changes to protocol revisions, bundle format, failure classes, check IDs, exit codes, or
capabilities must update `architecture.md`, `test-plan.md`, the iteration plan, and the risk
register before merge. Keep `mcpcheck/vendor/` byte-identical to upstream Blood commit
`0b6e712` unless a deliberate vendor update is recorded.
