# Security

## Scope

`mcpcheck` is a local command-line tool that launches a server process with exact argv and
speaks newline-delimited JSON-RPC over stdio. It has no network, TLS, HTTP, FFI, or database
surface. Capabilities requested by the app are limited to `.Fs`, `.Process`, `.Stdio`,
`.Env`, and `.Clock`; the mock fixture adds `.Clock`/`.Env` and `.Stdio` only.

## Reporting

Please report security issues privately through GitHub's **Security → Report a vulnerability**
(Security Advisories) for this repository rather than opening a public issue with exploit
details. Include the `mcpcheck` version, server command, and bundle/input that reproduces the
problem.

## Threat model notes

- **Untrusted server output.** Server stdout/stderr is untrusted: framing is bounded (4 MiB
  default), JSON/UTF-8 is validated, report previews escape control and invalid bytes, and
  bundle loads are bounded (64 MiB default) with SHA-256 transcript verification.
- **No shell interpolation.** Server commands are passed as exact argv words after `--`
  (`wrap`/`replay`/`conform`/`fuzz` never invoke a shell). The composite action parses its
  `server`/`args` inputs with shell-like quoting and runs argv directly.
- **Bundle sensitivity.** Recorded bundles contain everything the server sent, which may
  include secrets or personal data. Environment-variable values are never recorded, but no
  redaction is implemented. Treat bundles as sensitive CI artifacts and apply your own access
  controls/retention.
- **Process isolation.** Children are spawned with piped stdio in their own process group;
  timeouts/mismatches abort the group and reap the child. `wrap`'s single-threaded residual
  is documented in the README (deadline-bounded shutdown and reaping on all paths).
- **Capability purity.** CI runs a guard rejecting `.Net`, `.Ffi`, `.Unsafe`, `.Random`,
  `.Db`, or `allow_ffi` in package manifests.
