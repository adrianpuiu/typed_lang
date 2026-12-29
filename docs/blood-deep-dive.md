# Blood (`anomalyco/blood`) — Deep Dive: Strengths and Weaknesses

**Snapshot date:** 2026-12-28
**Repo examined:** `/tmp/opencode/blood` (shallow clone of `anomalyco/blood`, branch `dev`, commit `0b6e712`)
**Release binary exercised:** `blood v0.0.25 (store vintage #e480e909)`, `linux-x86_64`
**Task framing:** RUP Inception research iteration (read-only analysis) — artifacts in `docs/rup/`

---

## 1. What Blood is

Blood is an extremely ambitious, **self-hosted systems programming language** that tries to combine memory safety without a garbage collector, an effect/service system for dependency injection and capability control, linear types, structured concurrency, compile-time codegen (`@derive`), and built-in property-based/model-checking tools into one batteries-included toolchain.

It is also **very young**: the GitHub repository was created on 2026-12-12, sixteen days before this snapshot. It is labelled *early pre-alpha* with **no backward-compatibility promise before 1.0**, and it is not accepting outside PRs.

| Metric (measured/queried 2026-12-28)       | Value                                                                                  |
| ------------------------------------------ | -------------------------------------------------------------------------------------- |
| Stars / forks                              | ~19,059 / 788                                                                          |
| Contributors (GitHub API)                  | 13 listed; top contributor (`kitlangton`) dominates with 3,485 contributions           |
| Commits in local shallow clone             | 1 (`0b6e712`); releases `v0.0.19` … `v0.0.25` all in December                          |
| Open issues / closed issues                | ~3,324 / ~1,663 (GitHub search: 4,987 issues total); plus 358 open PRs                 |
| Open labels                                | bug 1,842, enhancement 1,438, P1 299, crash 29, miscompile 13, P0 9                    |
| Open issues by area                        | compiler 1,408, std 648, pkg 635, ui 368, tools 287                                    |
| `.blood` source in `compiler/`             | 2,385 files, **1,866,216 lines**                                                       |
| `.blood` source in `compiler+std+pkg+apps` | **6,138 files, 4,470,339 lines** (includes tests)                                      |
| Test volume                                | 42,051 `test ` blocks; 2,650 `*_tests.blood` files                                     |
| Packages                                   | 91 `pkg/*/package.blood` under `pkg/`                                                  |
| CI                                         | 17 workflows under `.github/workflows/`, ~10,372 lines total                           |
| Release artifacts                          | 51 MB `blood` binary, 4.7 MB `blood-dev`, plus a sealed `std-store/` (~200 MB on disk) |

The compiler is written in Blood (`compiler/`), the standard library in `std/`, ~90 first-party libraries in `pkg/` (HTTP, TLS, SQLite, PostgreSQL, Redis, regex, image, audio, compression, native GUI, GPU, model checking), and substantial apps in `apps/` (549 `.blood` files, ~391k lines).

---

## 2. Verdict at a glance

**What is impressive:** Blood is not vaporware. It has a coherent, deeply designed language model, a self-hosted compiler of ~1.87 million lines, unusually disciplined architecture documentation, 42k tests, real CI security gates, a working release binary, fast incremental checks, genuinely helpful diagnostics, and an enormous first-party ecosystem for a 16-day-old project.

**What is concerning:** It is a pre-alpha with active **silent miscompilation bugs** among its 9 open P0 issues, an ownership checker that its own security policy admits "still accepts some unsafe programs," unaudited crypto/TLS, no language backward compatibility, heavy build/resource requirements (a reported 22.6 GB peak build memory issue), and substantial language expressiveness gaps (capturing closures can't be stored, no trait objects/dynamic dispatch, no operator overloading, runtime-only contracts).

**Bottom line:** Fascinating and technically serious; ideal for study, experimentation, and research. **Not ready for production** and should be pinned to an exact release if tried. Watch P0/soundness trends and the closure/ownership maturities over the coming months.

---

## 3. Strengths (with evidence)

### 3.1 A coherent, unusually deep language model

- **Effects and services as types.** Functions declare `needs { std.sys.Fs }` and `fails { IoError }`; callers satisfy them via `provide { ... }` layers at `main`/test boundaries, and dependency injection is first-class (`std.sys.MemFs`, `Clock.Fixed`, `Tasks.Deterministic`). This makes IO/capabilities explicit and test seams built into the language rather than frameworks. Evidence: `skills/blood/SKILL.md`, `docs/guide/effects.md`, `docs/guide/concurrency.md`.
- **Ownership/borrows without lifetime annotations.** Move/`mut`/read parameters, views, origins inferred; semantics spelled out in 16 ownership rules (`docs/features/ownership-spec.md`: rules 1–14 and 16 built; rule 15 — storing capturing closures — is still design-only).
- **Linear types and predictable value layout.** `linear struct/enum`, zero GC/refcounting by default, 24-byte `str` with 23 bytes inline, 24-byte `buf<T>`, 8-byte `Box`; explicit sharing only via `Shared`/`Channel`/`Sink` (`docs/blood-defaults.md`, `skills/blood/references/language.md`).
- **Structured concurrency built in.** `scope`, `fork`, `all`, `race`, `with_timeout`, cancellation tokens, `Mutex`/`Atomic`/`Shared`, channels, bounded parallel helpers (`par_map`, work-stealing variants). Deterministic VM execution on fibers for tests (`docs/guide/concurrency.md`).
- **Compile-time codegen (`@derive`)** for JSON, CLI, HTTP, SQL, SoA, C ABI, bind.Pack, etc. (see `blood guide language` / `skills/blood/SKILL.md`).
- **No `unsafe` in normal user code.** Raw pointer/FFI operations require the `std.Unsafe` capability; downloaded packages cannot use it even with `allow_ffi` (`.github/SECURITY.md`). Trust still ultimately rests on runtime/`std`/LLVM/native code (see weaknesses).

### 3.2 Testing and verification as first-class citizens

- **Property-based testing with shrinking and deterministic replay.** Tests can take `(seed: u64, mut random: std.Tape)`; failing cases shrink and print replay tokens (`bt1_...`). Hands-on: a failing seeded test in my sample shrank in ~0.7 s (`14/192 probes`, reduced from case 535 to 1) and printed a replayable token and local values.
- **Dual execution engines.** `blood test --engine vm` runs without Clang using a deterministic VM with simulated time/fibers; native execution uses LLVM. My test with `provide { std.tasks.Tasks.Deterministic }` passed on the VM in 0.19 s; host-effect tests are refused on VM with a clear "host effects require native execution" message.
- **`pkg/verify`** is a pure-Blood verification library with shared failure IDs, tapes/shrinking, model checking, liveness/statechart models, and `Proof<A>` verdicts.
- **BIR verifier/prover** in `compiler/prove/` (~85k lines): fail-closed BIR checking with numeric and ownership abstract interpretation, explicitly without an SMT solver (`compiler/prove/README.md`). The compiler also uses proof obligations for totality checks (`totality_violation`).
- **Contracts/refinement types** (`requires`, `ensures`, `where`): useful for runtime checks; the docs are candid that these are runtime traps, not static proofs (`.github/SECURITY.md`).

### 3.3 Developer experience and tooling

- **Rich, coherent CLI:** `blood check`, `test`, `build`, `run`, `lint`, `map`, `show`, `guide`, `profile`, `bench`, `pkg`, `rewrite`, `update`, LSP, etc. `blood guide <topic>` ships an in-binary documentation set; `blood map --sig` and `blood show --docs` give live symbol lookup.
- **Fast incremental checking.** In a generated sample, `blood check` took ~0.2 s cold and ~0.02 s after a one-line edit; `blood test --engine vm` ~0.2 s. In the repo, `blood check compiler/own/` took 15.7 s first run and ~0.5 s warm on repeat. README claims ~0.2 s for a one-line change in its 3.6M-line codebase (consistent with the incremental `store_v2`/query architecture).
- **High-quality diagnostics.** Every error in my samples carried an explanatory hint and source span, e.g.:
  - `service_wiring`: "this call needs `std.sys.Fs` … write `needs { std.sys.Fs }`, or provide it at the root" plus exact signature syntax.
  - `type_mismatch`: "convert it with `.to_u8()`".
  - `moved_read_param`: "change parameter `u` to `move u: T` … or pass `u.clone()`".
  Errors include category tags (`[access]`, `[check]`, `[load]`) and stable names.
- **Release tooling:** generated `UPGRADE.md` and `api-diff.txt` assets per release; `blood rewrite --to X --from Y` with migration files (`releases/migrations/to-0.0.24.blood` had 135 rules) and `blood-dev release-diff --check`.

### 3.4 Serious compiler engineering discipline

- **Explicit architecture ownership and invariants.** `docs/invariants.md` assigns a single canonical owner to each compiler concern (parser, resolver, type checker, ownership, layout/ABI, queries/cache keys) and codifies rules like "Cache-key soundness" (full 256-bit digests, length-framed keys, no bespoke caches) and "No forced merging or surface bloat." `compiler/README.md` maps every stage (`syntax → check → own → prove → bir → emit/llvm → link`, plus `store_v2`/`query`, `drive`, `lsp`, `runner`).
- **Self-hosting with a disciplined bootstrap.** The compiler is built by a pinned release seed (`.github/release/seed.json`: `v0.0.25` with per-platform SHA-256s); new syntax must wait for a release because `std/`/`compiler/` must build with the older pinned compiler (`docs/compiler-workflow.md`). This is why near-daily pre-alpha releases exist.
- **Query/cache architecture.** A store-backed tracked-query engine (`compiler/query/` ~147k lines, `compiler/store_v2/`, `pkg/core/query.blood` with `Stage<R>`, `Reads`, `CacheKey`) and visibly sharded LLVM emission (`compiler/emit/direct.blood` `ShardPlan`, `FnShard`, receipt sealing) for incremental builds.
- **Test-heavy culture.** 42,051 `test` blocks; 2,650 dedicated `*_tests.blood` files; only **1** `TODO`/`FIXME` in all `.blood` sources (rg count). Tests sit next to each compiler stage (e.g. `compiler/prove/verify_bir_own_tests.blood` is 10.8k lines, `verify_bir_tests.blood` 12.3k lines).
- **CI depth.** 17 workflows, including `ci.yml`, `windows.yml` (2,233 lines), `compiler-release.yml`, crypto diligence workflows (`crypto-wycheproof.yml`, `crypto-ctgrind.yml`, `crypto-limbo.yml`, `crypto-binsec.yml`), `bsqlite-trust.yml`, `ratchet-diff.yml`, `bconform.yml`, and UI DXIL checks.

### 3.5 Ecosystem breadth and batteries-included scope

`pkg/` contains 91 packages, including substantial implementations of:
- networking/web: `http` (8 MB), `tls`, `quic`, `grpc`, `url`, `mime`;
- data: `bsqlite` (13 MB, own SQLite-compatible engine + trust tooling), `sql`, PostgreSQL/Redis/KV, `regex` (2.6 MB), `json`, `grammar`;
- systems/UI/media: native `ui` (17 MB; wgpu/Vulkan, Linux/Wayland/X11, Windows, Android host), `gpu`, `terminal`, `tui`, `vt`, `image` (2.7 MB), audio/math/crypto/compression;
- verification: `verify` (model checking/PBT).

There are also real apps (`apps/` 391k lines; e.g. `bgrep`, `bfd`, `bjq`, `bawk2`, blood-browser references) and a broad `std` (548k lines: BTree, collections, bytes, JSON, bigint, crypto, enc, IO, OS, FFI, runtime with sync primitives).

### 3.6 Documentation and norms

Docs are unusually extensive for a project this age: `AGENTS.md`, `docs/invariants.md`, `docs/style.md` (normative), `docs/blood-defaults.md`, `docs/compiler-workflow.md`, `docs/guide/{language,ownership,effects,concurrency,packages,perf,ffi,ui,testing}.md`, `skills/blood/SKILL.md` (a complete cheat sheet), `skills/blood/references/{language,traps,packages}.md`, `releases/v0.0.*.md`. They mark `(target)` for unshipped directions and honestly list traps and known gaps, which is rare and makes evaluation much easier.

---

## 4. Weaknesses and risks (with evidence)

### 4.1 Pre-alpha maturity and issue volume

- The README warns: **early pre-alpha, no backward compatibility before 1.0**. Release notes for `v0.0.24` list breaking enum changes and 135 migration rules in a single upgrade step.
- Nearly **3,324 open issues**, including **1,842 open bug reports**, **299 P1**, **9 P0**, **13 miscompile**, **29 crash**. Around **1,561 issues/PRs were opened in the last 24 hours** at snapshot time (GitHub search `created:>2026-12-27T18:00:00Z`) — evidence of intense usage churn and a backlog growing faster than triage.
- Issue labels referenced by the repo's own contributor docs (`label:pain`, `label:debt`) are not publicly visible via search (0 results), suggesting process documentation and tracker setup are still settling.
- Bus factor: 13 contributors; top contributor has 3,485 contributions versus the next at 792. Also, the repo "is not accepting outside PRs" per summary/repo norms, so external help is limited by design.

### 4.2 Reported soundness and correctness bugs (open P0 examples)

These are **open, reported** issues at snapshot time (not independently reproduced here; some may already be fixed on `dev`). They show the class of risk:

| Issue | Title / failure mode |
|---|---|
| #917 | `f(v, g(mut v))`: `f` sees `v` after `g` changed it — silent wrong result (evaluation order). |
| #3069 | `blood check` never terminates on `v = if left { v } else { w }` (compiler hang). |
| #2786 | `f32` array literals read the wrong slot; folded `f32` multiplies keep `f64` precision. |
| #3706 | `std.ffi.Ptr.read`/`MutPtr.read` on thin view `T` return the address instead of loading it. |
| #4424 | `wasm32` release builds miscompile `(x << a) >> b` on `u16` elements (LLVM bug exposed by default `simd128`). |
| #5180 | Comparison operators and `@derive(Eq, Ord)` silently bypass custom `impl std.Eq`/`Ord` on refined types. |
| #5452 | `Result<T,E>?` inside `try`/`catch` or `fails { E }` is hijacked by enclosing `-> Result<U,F>` (silent `catch` bypass). |
| #5652 | `?` on `Option`/`Result` inside closures with inferred return type fails to resolve `s.ret` (silent runtime miscompilation + false rejections). |
| #5465 | Recursive `provide` with delegating layer passes `check`, fails `build`/`test` with malformed construct and blows up `instance` passes. |

Anecdotal open bugs also include non-termination, borrow-checker false rejections (e.g. #1610 named `view str` refused; #10794 returning `same(if …)` refused), and CLI gaps (e.g. #10796 `blood map --deps` silently caps at 25 edges). Several open issues are in `std` (648 area/std) and packages (635) rather than only the core compiler.

### 4.3 Language expressiveness gaps and sharp edges

- **Capturing closures cannot be stored yet** (ownership rule 15 is design-only), restricting callback/abstraction patterns (`docs/features/ownership-spec.md`).
- **No trait objects / dynamic dispatch:** `dyn Shape` fails `unsupported_type`; use enums or generics (language.md).
- **No imports:** qualified paths only; **no arithmetic operator overloading**; **no `as` casts** (explicit conversion methods forced); `std.Binary` replaced by `@derive(bind.Pack)`; no `String`/`Substring` (use `str`/`std.bytes.Bytes`) — `blood guide traps`, `skills/blood/references/traps.md`.
- **No guaranteed tail-call elimination**; unbounded tail recursion can overflow stack (use `loop`/`continue`).
- **Contracts/refinement `where` types are runtime checks**, not static proofs; `blood check` vs `build` differ in totality proving (e.g. `totality_violation` requires build-time proof of concrete method effects).
- **HashDoS by default:** `std.Map`/`Set`/`OrderedMap` are unseeded; untrusted keys require `std.SecureMap`; HTTP works around it by scanning headers (`docs/blood-defaults.md`).
- **Verbose/quirky ergonomics:** `.get()` clones silently (`get_view` to borrow); loop state passes via `continue(..)`; `loop` needs `break`/`return`; no `Vec.first()/last()`/`iter()`, no positional rest patterns, comments only `//` (no `/* */`), several keywords reserved (`region`, `recur`, `test`). Traps doc is long because the language has many rules to internalize.
- **Memory defaults retain freed blocks per thread** (free lists/slabs), so RSS stays above live data after bursts; tunable only via env vars (`BLOOD_RT_NOCACHE`, etc.).

### 4.4 Security boundaries and unaudited components

From `.github/SECURITY.md` and `docs/blood-defaults.md` (explicit, candid warnings):
- **Ownership checker is "early pre-alpha and still accepts some unsafe programs."** Safe-code memory corruption is a reportable vulnerability class — meaning the core safety promise is not yet guaranteed.
- **Cryptography and TLS are unaudited:** `std.crypto`, BLAKE3 in `std.hash`, `pkg/bls`, `pkg/jwt`, `pkg/kzg`, `pkg/merkle`, `pkg/secp256k1`, `pkg/tls`, `pkg/tls/io`, `pkg/http/tls`. TLS is **TLS 1.3 only with no revocation check**; docs recommend terminating TLS in Caddy/nginx/HAProxy/Cloudflare.
- Constant-time test gaps: no dynamic constant-time test on arm64 (or hardware-accelerated code), `--dev` builds lack constant-time tests, Argon2 is outside checks.
- **Native code is trusted, not sandboxed.** `allow_ffi: true` grants native code all process privileges; in your own workspace, `caps` only limits a package if its own manifest sets it, and doesn't limit caller-passed services.
- **Build cache is a trust boundary:** "don't use a `.blood/` folder that came with a repository you don't trust."
- Non-Blood code remains: 70 `.c` files (~89k lines) and 44 `.h` files for UI host shells (`pkg/ui/linux`, `pkg/ui/win`, `android/host`), OpenSSL interop, libc/profiling tools, etc. So "everything in Blood" is approximately true for the compiler/std/pkgs but host/runtime layers are still C.

### 4.5 Platform, toolchain, and resource costs

- **Clang is mandatory for native output** (`Clang 16+`; UI on Linux needs Clang 19+, Vulkan, `wgpu-native` v29, Wayland/XCB/xkbcommon/FreeType/HarfBuzz/Fontconfig dev packages). In this analysis environment no Clang was installed and native `blood test`/`blood run`/`blood build` all failed with a clear install hint. Only the VM test engine worked. This also prevented running the compiler's own test suite here (open question: current compiler test pass rate).
- **Hard CPU baseline:** x86-64 builds default to `x86-64-v3` (AVX2, Haswell/Zen+), macOS 15+ Apple Silicon only (Intel macOS cross-compile only), Linux arm64 needs Graviton2/RPi5-class, **Windows support is experimental throughout 0.x**. Older machines require `BLOOD_CPU=generic` or won't start.
- **Footprint:** release ships a 51 MB `blood` binary and a ~200 MB `std-store/` (~140 MB compressed tarball); the repo checkout is ~253 MB excluding `.git` (~310 MB with it) and compiler source alone is ~104 MB.
- **Heavy build memory/time:** open issue #10771 reports building `blood-browser` (a real app) with `blood 0.0.21` consumed **22.6 GB peak memory footprint and 25m21s** on an 8 GB M2 Mac, and `blood test pkg/app` was killed after 22 minutes / 12 GB swap. Whether this is fixed in 0.0.25 is not verified here, but it demonstrates the scaling envelope of the self-hosted compiler on large app workspaces.
- UI stack has a large native/hardware surface (Vulkan/wgpu, platform host shims, browser backend) that will be hard to keep portable.

### 4.6 Process constraints and contributor friction

- **New syntax waits for a release:** `.github/release/seed.json` pins the previous release to build the compiler; features added today can't be used in `std/`/`compiler/` until the next release is pinned (`docs/compiler-workflow.md`). This slows language evolution and makes bootstrap a recurring risk.
- **Zero backward compatibility + near-daily releases** create constant migration work (`blood rewrite --to … --from …`; v0.0.24 notes list known upgrade bugs).
- **Not accepting outside PRs** + 13 contributors + massive monorepo (~4.5M lines of `.blood` across compiler/std/pkg/apps, 6,138 files). Reviewing or contributing requires absorbing a large normative rule set (`AGENTS.md`, `docs/invariants.md`, `docs/style.md`, `skills/blood/SKILL.md`, plus area `AGENTS.md` files).
- **Docs proliferation:** many overlapping normative documents and generated references (`skills/blood/references/packages.md` is generated from manifests); keeping them in sync is itself a maintenance load (there are drift tests, e.g. `editor_drift_tests.blood`, `verdict_env_drift_tests.blood`, showing awareness of the problem).
- **No Python/JS tooling?** At least the repo has 14 JS/TS files and 13 Rust files (mostly tooling/benchmarks), but `AGENTS.md` enforces "all code in Blood, Python forbidden" for repo code, narrowing the contributor pool and forcing custom tooling (`blood-dev`, `apps/bdev`).

### 4.7 Complexity and scaling unknowns

- The compiler is huge: `compiler/drive` ~294k lines, `llvm` ~194k, `check` ~169k, `emit` ~162k, `query` ~147k, `own` ~126k, `eval` ~111k, `drive_core` ~98k, `prove` ~85k. The architecture is modular and owned, but this is a very large self-hosted compiler with a custom incremental query store and custom native assembler/backends (`asm/`, `dev_x64/`, `dev_arm64/`), multiplying surfaces for bugs.
- Self-hosting + aggressive incrementality + sharded native codegen + custom prover + custom backends is a lot of novel machinery; correctness evidence to date is issue-driven and the open miscompiles show the risk is real.
- Documentation sometimes states intended invariants as `(target)` not yet shipped (e.g. cache-key registry, IR-skipping keys) — readers must distinguish current implementation from locked direction.

---

## 5. Hands-on results (v0.0.25, Linux x86_64, no Clang installed)

| Experiment | Result |
|---|---|
| `blood --version` | `blood 0.0.25 (store vintage #e480e909)`; checksum matched release `SHA256SUMS.txt` (`0c5e9087…fd7e84`). |
| `blood new hello` | Created `main.blood`, `package.blood`, `AGENTS.md`, `.gitignore`; small `greet`/`main`+test scaffold. |
| `blood check` (hello) | `ok: check`, 0.20 s first, 0.02 s after a one-line edit. |
| `blood test --engine vm` (hello) | `ok listed=0 picked=1 executed=1 passed=1 failed=0 skipped=0 refused=0`, ~0.19–0.21 s. |
| `blood test` (native) | Refused cleanly with Clang-install hint (no Clang in environment). |
| `blood test --engine vm` on PBT sample | Failing test shrunk from 535 to 1 (`14/192 probes`), printed 14-field state, locals, `bt1_…` replay token and `--replay` command; 0.76 s total. |
| VM test with `provide { std.sys.MemFs }` + file effect | Refused with "host effects require native execution" (expected VM limitation; native path untested here). |
| `blood map . --sig`, `blood show hello.greet --docs` | Worked; listed live signatures from package and bundled `std` (e.g. `main.blood: pub fn main() needs { std.sys.Stdio } fails { std.sys.IoError }`; many `std.Map.*` signatures). |
| `blood check compiler/own/` (in repo) | `ok: check`; 15.66 s first run, ~0.5 s repeat (warm store). |
| Error diagnostics sample | Three independent diagnostics each with span, category, and actionable hint (`moved_read_param`, `service_wiring`, `type_mismatch`). Note: a whole-file undefined name stopped earlier phases before later errors were shown (`[load] rejected unbound_name` with "did you mean…"). |
| `blood guide` / `--help-all` | Extensive in-binary docs and flags (test `--seeds`, `--fuzz`, `--replay`, `--shrink-probes`, `--engine vm|native`, sanitizers, PGO/LTO, cross-target, emit dylib/staticlib/ir, etc.). |

---

## 6. Who should consider Blood now?

- **Good fit today:** programming-language enthusiasts, compiler/systems researchers, people interested in effect systems, linear/ownership type systems without lifetimes, deterministic testing, or self-hosted compiler engineering. It is an unusually rich artifact to study and prototype with, and `blood test --engine vm` lowers the barrier to trying code without a full native toolchain.
- **Poor fit today:** production services, security-sensitive code (crypto/TLS), teams needing API stability or LTS behavior, CI on older CPUs/OSes, Windows-dependent teams, and anyone with tight build-memory budgets on large workspaces until the memory issue class is resolved.
- **If you experiment:** pin an exact release and verify its SHA-256, install Clang 16+ (19+ for Linux UI) and lld, set `BLOOD_CACHE_DIR` to a `chmod 700` directory (it refuses group/world-writable paths — observed), keep `.blood/` out of untrusted repos, prefer `std.SecureMap` for untrusted keys, and avoid `std.crypto`/`pkg/tls` for real secrets. Track the P0/miscompile labels before relying on safe-code soundness.

---

## 7. Evidence map & limitations

**Primary files read (in `/tmp/opencode/blood`):**
`README.md`, `AGENTS.md`, `.github/SECURITY.md`, `docs/invariants.md`, `docs/blood-defaults.md`, `docs/compiler-workflow.md`, `docs/style.md`, `docs/guide/{effects,concurrency,packages}.md`, `skills/blood/SKILL.md`, `skills/blood/references/{language,traps,packages}.md`, `docs/features/ownership-spec.md`, `compiler/README.md` + several area `AGENTS.md`, `compiler/prove/README.md`, `pkg/verify/README.md`, `releases/v0.0.{23,24,25}.md`, `.github/release/seed.json`.

**Commands used:**
- Repo metrics: `gh api repos/anomalyco/blood`, `gh api search/issues?q=repo:anomalyco/blood+state:open+label:…`, `gh issue view`, local Python line counts, `find`/`rg`.
- Source inspection: `rg -n` across `compiler/`, `std/`, `pkg/`, `docs/`; directory/wc checks.
- Binary: downloaded `v0.0.25` linux-x86_64 tarball and verified SHA-256 against `SHA256SUMS.txt`; ran `blood --version`, `--help-all`, `guide`, `new`, `check`, `test --engine vm`, `map`, `show`, `lint` in `/tmp/opencode/blood-try`.

**Limitations / open questions:**
- No Clang was available, so **native builds, native tests, compiler self-tests, and `blood build --dev blood.drive.main` were not run**. Compiler test pass rate and actual bootstrap from seed are unverified.
- Issue evidence is from the public tracker snapshot; I did not reproduce P0 bugs individually, and some may be fixed on `dev` after `v0.0.25`/commit `0b6e712`.
- Metrics are a 2026-12-28 snapshot of a fast-moving repo (near-daily releases; >1.5k items opened in 24h).
- "Stakeholders" beyond the requesting user are unknown (noted as unknown in RUP vision); no production adoption decision was made.
