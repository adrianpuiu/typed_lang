# vision

## Problem
The user needs an evidence-based, deep-dive assessment of the `anomalyco/blood` programming language repository: what its design and implementation genuinely offer, where its current weaknesses and risks are, and whether it is worth adopting or tracking. Claims in the repo's README are rapidly changing and self-promotional, so an independent read of source, docs, issues, releases, and hands-on CLI behavior is needed before making any decision.

## Stakeholders
- Requesting user (decision-maker evaluating Blood): **known**.
- Other stakeholders (e.g. team/production owners): not stated by the user — unknown, to be confirmed if follow-up work is planned.

## Scope
In scope (Inception research iteration, read-only):
- Inspect the cloned repo at `/tmp/opencode/blood` (shallow, commit `0b6e712`, branch `dev`) and the public GitHub metadata/issues/releases for `anomalyco/blood` as of 2026-12-28.
- Read top-level docs, language/ownership/effects/concurrency/testing guides, security and compiler architecture notes, and key compiler/std/package source layout and metrics.
- Run the downloaded release binary `v0.0.25` (`linux-x86_64`) on generated sample projects: `blood check`, `blood test --engine vm`, `blood map`, `blood show`, diagnostics, and timing.
- Produce a written strengths/weaknesses report with concrete file paths, commands, and issue references.

Out of scope:
- Changing Blood source or opening issues/PRs.
- Building the Blood compiler from source or running native (Clang-backed) builds/tests (blocked: no Clang in this environment).
- Making the user's final adoption decision.

Full RUP is too heavy for this small, low-risk, time-boxed analysis; only a lightweight Inception (vision, business case, risk list) plus one iteration-plan entry is kept.
