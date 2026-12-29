# mcpcheck workspace

Blood workspace for `mcpcheck` (stdio MCP record/replay/conformance CLI) and the
`mock_server` fixture. Blood `v0.0.25`; vendored unmodified `pkg/jsonrpc`, `pkg/mcp`, and
`pkg/mcp/stdio` from commit `0b6e712`.

After edits run, from this directory:

```sh
blood check apps/mcpcheck fixtures/mock_server
blood test --engine vm --skip-tag native --skip-tag integration -k mcpcheck
```

Native lanes need Clang:

```sh
blood build mcpcheck.main -o build/mcpcheck
blood build mock_server.main -o build/mock_server
MCPCHECK_BIN="$PWD/build/mcpcheck" MOCK_SERVER="$PWD/build/mock_server" \
  blood test --engine native -k mcpcheck --timeout 120
```

Host-effect unit tests are tagged `native`; child-process scenarios are tagged
`integration`. Keep `apps/mcpcheck/package.blood` caps at `.Fs`, `.Process`, `.Stdio`,
`.Env`, `.Clock` (no `.Net`/`.Ffi`/`.Unsafe`/`.Random`/`.Scheduler`/`.Db`, no `allow_ffi`).
