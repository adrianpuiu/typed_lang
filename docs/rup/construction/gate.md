# gate

- [x] System and integration tests pass
- [x] Ready for users

Status (2026-12-29): E2 and E3 complete on Linux x86_64 (Blood 0.0.25, Clang 21.1.8):
`blood check` clean; VM 90/90; native unit 101/101; full native 111/111 (10 integration
tests) covering wrap→replay, the 35-case conform matrix + targeted bug modes, fuzz
determinism/shrink/replay, JUnit/SARIF goldens and exit codes 0/1/2, notification handling,
no-FD-growth hygiene; purity guard clean.

E3 evidence: composite `action.yml` + `mcpcheck/scripts/action-run.sh` self-test
(`mcpcheck/scripts/action-selftest.sh`) passes locally and `.github/workflows/mcpcheck-action-selftest.yml`
exercises the action through `uses: ./`; dogfood report `docs/dogfood-report.md` covers five
pinned real stdio servers with no open P0 harness defects; README documents build/usage,
supported revisions, exit codes, bundle sensitivity warning and known limitations.

Known residuals accepted for Construction: `wrap` single-threaded idle-window limitation
(server exiting while waiting for next client input, or response slower than 50 ms window),
macOS smoke workflow authored but not run locally, bundles may contain sensitive payloads
(no redaction), and real servers' non-conformance findings documented in the dogfood report.
Transition deployment/acceptance sign-off remains in `docs/rup/transition/`.
