# business-case

## Value
- Replaces marketing claims with independently verified evidence from source, issue tracker, release artifacts, and hands-on CLI runs.
- Surfaces adoption-blocking risks early (soundness/P0 miscompiles, pre-alpha churn, unaudited crypto/TLS, platform/toolchain constraints, memory/build cost, ownership/closure limitations) before time is invested in the language.
- Produces a durable Markdown report and RUP risk register that can be revisited as Blood matures.

## Cost
- One short research iteration (roughly 1–2 hours of agent work); no code changes, no paid services, no production risk.
- Minor cost: downloaded ~140 MB release tarball into `/tmp/opencode`; used existing local mirror of the repo.

## Go or no-go
Go. The analysis is complete and the report (`docs/blood-deep-dive.md`) delivers the requested findings. Gate criteria are satisfied for this Inception: the requested scope was agreed by the user's task statement, and the value clearly exceeds the small cost.
