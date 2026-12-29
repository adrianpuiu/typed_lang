# gate

- [x] Architecture baseline runs and is tested
- [x] Major risks retired or mitigated

Evidence (2026-12-29, local machine: Blood `0.0.25` at `~/.blood/bin/blood`, store vintage `#e480e909`; Ubuntu Clang 21.1.8; commands run from `mcpcheck/`):

| Lane | Command | Result |
|---|---|---|
| Static check | `blood check apps/mcpcheck fixtures/mock_server` | ok |
| VM unit | `blood test --engine vm --skip-tag native --skip-tag integration -k mcpcheck` | 65/65 passed, 0 refused |
| Native build | `blood build mcpcheck.main -o build/mcpcheck`; `blood build mock_server.main -o build/mock_server` | both built |
| Native unit | `blood test --engine native --skip-tag integration -k mcpcheck` | 75/75 passed |
| Native integration | `MCPCHECK_BIN=$PWD/build/mcpcheck MOCK_SERVER=$PWD/build/mock_server blood test --engine native -k mcpcheck --timeout 120` | 80/80 passed (5 integration tests) |
| Purity guard | `grep -nE '\.Net|\.Ffi|\.Unsafe|\.Random|\.Db|allow_ffi' apps/mcpcheck/package.blood fixtures/mock_server/package.blood` | no matches |

Integration coverage in the 80/80 run: wrap→bundle→replay against `ok` passes (repeated); `schema-drift` fails at the first divergent frame (`seq 4`, `request: method=tools/list id=2`) with raw expected/actual and JSON diff; `hang` → `timeout`; `crash-mid` → `unexpected-exit`; `extra-frame` → `unexpected-frame`; `exit-1` → `exit-status-mismatch`; conform `2025-11-25` passes 5/5; CLI subprocess replay writes JUnit with `tests="1"`/`failures="0"` (and `failures="1"` for drift) and maps exit codes 0/1; `wrap` against `exit-early` records an incomplete bundle and `hang` aborts at the shutdown deadline; five repeated timeout replays show no `/proc/self/fd` growth.

Deviations and residuals are recorded in `architecture.md` (R2) and `test-plan.md`: `wrap` is single-threaded, writes client lines one at a time, and drains a 50 ms idle window (no stdin pump task); a server exiting only while `wrap` waits for the client's next input, or a response slower than the idle window, remains an E2 hardening item. CI (`.github/workflows/mcpcheck-e1.yml`) reproduces every lane above; the macOS smoke job is authored but not run locally.
