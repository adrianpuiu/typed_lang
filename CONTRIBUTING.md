# Contributing

## Prerequisites

- Linux x86_64 (gate authority) or macOS arm64 smoke environment
- Blood `0.0.25` (toolchain pinned by `mcpcheck/` design and CI)
- Clang 16+ for native builds/tests
- `git`, `python3` (used only by action/dogfood helper scripts)

## Development workflow

1. Fork/branch from `main`.
2. Work in `mcpcheck/` (Blood workspace). Keep vendored `pkg/jsonrpc`, `pkg/mcp`, and
   `pkg/mcp/stdio` unmodified from Blood commit `0b6e712` unless a deliberate vendor update is
   part of the change and documented in the change log.
3. Follow TDD for protocol/parser/check/fuzz logic: add a failing VM test first, verify RED,
   implement minimally, verify GREEN.
4. Run the required lanes from `mcpcheck/`:

```sh
blood check apps/mcpcheck fixtures/mock_server
blood test --engine vm --skip-tag native --skip-tag integration -k mcpcheck
blood build mcpcheck.main -o build/mcpcheck
blood build mock_server.main -o build/mock_server
MCPCHECK_BIN="$PWD/build/mcpcheck" MOCK_SERVER="$PWD/build/mock_server" \
  blood test --engine native -k mcpcheck --timeout 180
./scripts/action-selftest.sh
```

5. Keep capabilities minimal: `apps/mcpcheck/package.blood` uses only `.Fs`, `.Process`,
   `.Stdio`, `.Env`, `.Clock`; no `.Net`, `.Ffi`, `.Unsafe`, `.Random`, `.Db`, or `allow_ffi`.
   `fixtures/mock_server` uses `.Stdio`, `.Clock`, `.Env`.
6. Update documentation and RUP artifacts for changes to protocol revisions, bundle format,
   failure classes, check IDs, exit codes, or capabilities:
   - `docs/rup/elaboration/architecture.md` and `test-plan.md`
   - `docs/rup/elaboration/iteration-plan.md` and `docs/rup/construction/iteration-plan.md`
   - `docs/rup/inception/risk-list.md`
   - `docs/dogfood-report.md` if real-server behavior/triage changes
7. Never commit secrets or recorded bundles containing sensitive server data. Build outputs
   are ignored via `.gitignore`.

## Adding checks/modes

- Conformance checks live in `apps/mcpcheck/conform.blood` with pure expectations tested in
  `conform_tests.blood`; keep the 15-check / 35-case matrix contract unless a documented
  change-control update adjusts it.
- Mock bug modes live in `fixtures/mock_server/main.blood`; add a targeted native integration
  test in `apps/mcpcheck/integration_tests.blood` for every new mode.
- Report/SARIF changes need structural, deterministic, and golden coverage.

## Pull requests

Use the repository issue tracker for bugs/feature proposals. PRs should state which lanes ran
and include command outputs or CI links; explain any residual limitation explicitly rather
than marking gates checked without evidence.
