# deployment-plan

## Rollout

`mcpcheck` is a local CLI distributed as source in this workspace. Build with Blood 0.0.25
and Clang 16+ (`blood build mcpcheck.main -o build/mcpcheck`), or consume the composite
`action.yml` from a workflow with `mcpcheck-bin` pointing at a prebuilt binary. In CI,
install the pinned Blood toolchain (0.0.25), build `mcpcheck` and the `mock_server` fixture,
and run the Linux lanes: `blood check`, VM unit lane, native unit lane, full native lane,
purity guard, and action self-test. Persist JUnit/SARIF reports and dogfood logs as CI
artifacts. No server/network deployment is required; local execution is the deployment unit.

## Rollback

Pin the previous `mcpcheck` binary or action ref (`uses: owner/repo/path@ref` / `mcpcheck-bin`)
and rerun the affected workflow. Bundles are format-versioned (`format: 1`) and include a
SHA-256 transcript checksum; a malformed/corrupted bundle fails with exit code 2 rather than
silently replaying. To roll back the toolchain, reinstall Blood `0.0.25` and rebuild from the
matching commit; vendored `pkg/jsonrpc` and `pkg/mcp` from commit `0b6e712` stay pinned.

## Training

Use `mcpcheck/README.md` for the quickstart (`wrap` → `replay --ci`, `conform --protocol all`,
`fuzz --replay`), exit-code contract (0/1/2), report flags, supported MCP revisions, bundle
sensitivity warning, and known limitations. The action inputs (`command`, `server`, `args`,
`bundle`, `junit`, `sarif`, `mcpcheck-bin`, `blood-version`, `artifact-name`) are documented
in `action.yml`. Dogfood triage examples live in `docs/dogfood-report.md`.
