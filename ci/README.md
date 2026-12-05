CI helpers and notes for running fmt, clippy, tests, and optional nightly jobs.

## Workflow: `.github/workflows/ci.yml`

- **`test` job** — runs on stable/beta/nightly, all on ubuntu, plus stable
  on windows, macos, and `ubuntu-24.04-arm` (Linux ARM; macOS runners are
  already Apple Silicon): `cargo fmt --all --check`, then clippy/tests with
  `--features async,no_std,perf,fuzz,edge` (every feature *except*
  `compile-fail`) so the Tokio-backed async test, the proptest property
  tests, and the Criterion bench code path are all checked, not just the
  defaults. `compile-fail` is deliberately excluded here — see the
  `trybuild` job. The `no_std` feature also enables `core-tests`'
  `tests/no_std_check.rs`, a genuinely `#![no_std]`-marked integration test
  — so this job (and `nextest`/`coverage`, which enable the same feature)
  actually verifies the "usable under `#![no_std]`" claim on
  `no_std_support`, not just the code review/convention it used to rely on.
- **`nextest` job** — runs on stable only: `cargo nextest run --workspace
  --features async,no_std,perf,fuzz,edge --message-format libtest-json` >
  `nextest.json` (with `NEXTEST_EXPERIMENTAL_LIBTEST_JSON=1` — the JSON
  format is experimental in nextest and exits 95 without it), uploaded as
  the `nextest-json` artifact. Demonstrates
  [cargo-nextest](https://nexte.st/) as an opt-in alternative runner;
  `cargo test` stays the primary, dependency-free supported path (see
  `CONTRIBUTING.md`). The JSON event stream is the machine-readable test
  report — see [`docs/machine-readable-outputs.md`](../docs/machine-readable-outputs.md).
  Output is redirected (not piped) so a test failure still fails the step.
  Note nextest doesn't run doc-tests — a real nextest limitation, not
  something to fix here.
- **`trybuild` job** — runs on stable only: `cargo test -p syntax-tests
  --features compile-fail`. Isolated from the `test` job's multi-toolchain
  matrix because trybuild's UI tests assert on `rustc`'s exact diagnostic
  text (`tests/ui/fail/*.stderr` in `syntax-tests`), which can drift
  between toolchain channels — pinning to stable keeps it stable to run,
  pun intended.
- **`loom` job** — runs on stable only: `cargo test -p semantic-tests
  --features loom`, exhaustively exploring thread interleavings for
  `shared_counter_after_workers` via [loom](https://github.com/tokio-rs/loom)
  instead of relying on whatever interleaving the OS scheduler happens to
  pick. Isolated from the `test` matrix for the same reason as `trybuild`:
  the result doesn't depend on toolchain/OS, and exhaustive search is slower
  than a normal test run, so repeating it 6x across the matrix would add
  cost without adding signal. See "Concurrency-permutation test" in
  [`docs/adding-tests.md`](../docs/adding-tests.md).
- **`miri` job** — runs on nightly (with the `miri` component) only:
  `cargo +nightly miri test -p core-tests -p semantic-tests`, interpreting
  the program to detect undefined behavior and data races that native
  execution — and fuzzing — miss. `shared_counter_after_workers`'
  `Arc<Mutex>` pattern is exactly what Miri is built to check. Isolated
  and scoped like `loom`/`trybuild`: UB detection is toolchain/OS-
  independent and interpretation is 10-50x slower than native execution,
  so repeating it across the `test` matrix would add cost without signal.
  Scoped to two crates with default features because Miri can't run the
  other categories' tooling (tokio's runtime, loom's instrumentation,
  Criterion benches, trybuild's rustc-spawning UI tests). See "Run Miri
  on the UB-prone corners" in
  [`docs/best-practices.md`](../docs/best-practices.md).
- **`fuzz-build` job** — runs on nightly only: installs `cargo-fuzz`,
  builds the targets under `fuzz/` (`cargo fuzz build`), then does a short
  (10-second) smoke run of each target seeded from the committed
  `fuzz/seed_corpus/<target>/` — enough to catch a broken harness (panics
  immediately), not a real fuzzing campaign. On the daily `schedule`
  trigger only (not on push/PR), it additionally runs a longer (4-minute
  per target) campaign — see [`docs/fuzzing.md`](../docs/fuzzing.md) for
  running an even longer one locally, plus corpus/crash-minimization and
  coverage tooling. `fuzz/` is a detached workspace (see its own
  `[workspace]` table), so it's never part of the main `cargo test
  --workspace` run.
- **`coverage` job** — runs on nightly (needed for `--doctests`, below):
  `cargo llvm-cov --workspace --all-features --doctests --html
  --output-dir target/llvm-cov`, uploaded as the `coverage-html`
  artifact. The output directory is pinned explicitly (the default is
  `target/llvm-cov`, with `--html` writing to its `html` subdirectory),
  and a `verify coverage HTML report` step fails the job if
  `target/llvm-cov/html/index.html` is absent; the upload also uses
  `if-no-files-found: error`, so a report that silently stops being
  produced is a loud failure rather than a green run with no artifact. `--doctests` counts the `///` examples toward
  coverage too, not just `#[test]`s — it's implemented via rustdoc's
  unstable `--persist-doctests`, which only the nightly compiler accepts.
  Informational — doesn't gate merges on a threshold; see
  `scripts/coverage.sh` to run the same thing locally. Also emits an LCOV
  report (`coverage-lcov` artifact) — the standard machine-readable
  coverage format, see
  [`docs/machine-readable-outputs.md`](../docs/machine-readable-outputs.md).
  Also has an optional, off-by-default coverage % badge step — see
  "Coverage badge setup" below.
- **`udeps` job** — runs on nightly only: `cargo udeps --workspace
  --all-features`, checking for unused dependencies. Informational — it
  never gates CI. The check runs with `set +e`; its exit code and output
  are written to the job summary (last 60 lines) and the step exits 0
  either way. That gives the same "never fails the build" behavior as
  `continue-on-error: true` without the yellow "continued error"
  annotation, and it also covers a failed `cargo-udeps` install (the
  install step is `continue-on-error` and the check step reports "not
  installed" instead of failing). cargo-udeps analyzes one feature
  combination at a time, so a dependency only used behind a different
  feature selection can look unused (a false positive, not a real
  finding); review the summary manually. Reproduce locally with:
  `cargo install cargo-udeps --locked && cargo udeps --workspace
  --all-features`.
- **`msrv` job** — installs Rust 1.75 (the workspace's declared
  `rust-version`) and runs `cargo check`/`cargo test` with default features
  only, verifying the MSRV promise actually holds instead of just asserting
  it in docs. Doesn't use `--locked`: the committed `Cargo.lock` is lockfile
  format v4, which needs Cargo >= 1.78 to read, so the job deletes it and
  lets 1.75 regenerate a compatible lock (this only affects the ephemeral
  CI checkout). `performance-tests` is excluded from the `cargo test` step:
  its Criterion dev-dependency resolves `clap_lex` 1.1.x, whose manifest
  requires the edition2024 Cargo feature that 1.75 can't parse. That's a
  dev-dependency of the benchmark crate, not the library source —
  `cargo check --workspace` passes on 1.75, and
  `cargo test --workspace --exclude performance-tests` passes. See the
  "MSRV" section of the root `README.md` for the same caveat and the
  local equivalent (delete/rename `Cargo.lock` on 1.75).
- **`hack` job** — runs on stable only: `cargo hack test --workspace
  --feature-powerset --exclude-features compile-fail`. The `test` job's
  fixed `--features async,no_std,perf,fuzz,edge,snapshot` list only ever
  builds *one* combination; a pairing it never selects (e.g. `no_std` +
  `async` together) can still be broken. cargo-hack checks each crate's own
  feature powerset independently, so a failure is attributed to the crate
  that actually has the broken combination. `compile-fail` is excluded for
  the same reason as in the `test` job — see the `trybuild` job above.
- **`minimal-versions` job** — runs on nightly (needed for the `-Z
  minimal-versions` resolution step `cargo minimal-versions` performs
  internally): `cargo minimal-versions test --workspace --exclude
  performance-tests`. Re-resolves every dependency down to the *lowest*
  version each `Cargo.toml` constraint allows, instead of the newest
  semver-compatible one `cargo test` would normally pick — catches a
  `Cargo.toml` requirement that's looser than what the code actually needs.
  `performance-tests` is excluded for the same reason as in the `msrv` job:
  Criterion's own transitive graph floors well above what this template's
  version claims are about.
- **`deny` job** — runs `cargo-deny check` (licenses, security advisories,
  banned/duplicate dependencies, untrusted sources) against both the main
  workspace and the detached `fuzz/` workspace, then emits
  `cargo deny --format sarif check` (`--format` is a global cargo-deny
  flag, placed before the subcommand) and uploads it to GitHub code scanning
  (`security-events: write` is scoped to this job; the upload is
  `continue-on-error` since code scanning needs to be enabled on the
  repo). Config lives in
  [`deny.toml`](../deny.toml).
- **`docs` job** — runs on stable only: `cargo doc --workspace
  --all-features --no-deps` with `RUSTDOCFLAGS=-D warnings`, catching
  broken intra-doc links and other rustdoc-only lints. Added after a
  broken `` [`slice::dedup`] `` link shipped uncaught — clippy's own
  `-D warnings` doesn't cover rustdoc's separate lint pass.
- **`adoption` job** — runs on stable only: verifies the template's core
  promise (a fresh adopter gets a passing `cargo test --workspace`) by
  exercising both adoption paths from [`docs/adoption.md`](../docs/adoption.md)
  end-to-end via `scripts/adoption-check.sh`: (1) `cargo generate --path .`
  output, then `cargo test --workspace` in the generated copy — the
  "fresh git history" path; (2) RustForge's `crates/` copied into a
  synthetic host workspace (its own root package, with the
  `[workspace.package]` / `[workspace.lints.rust]` inheritance tables the
  copied crates depend on — the one gotcha that broke during manual
  testing), then `cargo test --workspace` there — the "copy `crates/` into
  your existing workspace" path. Isolated from the `test` matrix for the
  same reason as `loom`/`trybuild`: the adoption flow is structural
  (workspace members, inheritance tables, crate paths), not
  toolchain-sensitive, and the default-feature run is the lightest
  possible suite. The job's cost is dominated by the one-time
  `cargo install cargo-generate`. `just adopt-test` runs the same two legs
  locally (the `cargo-generate` leg self-skips when the tool isn't
  installed, like the deny step in `just full-ci`). A third step,
  `scripts/eval-harness.sh examples/sample-candidate`, verifies the
  evaluation harness end-to-end against the bundled sample candidate —
  see [`docs/evaluation-harness.md`](../docs/evaluation-harness.md).
- **`reports` job** — runs on stable only: emits the machine-readable
  reports automated consumers (CI dashboards, AI evaluators, code
  scanning) need — clippy diagnostics as JSON (`clippy-json` artifact)
  plus SARIF uploaded to GitHub code scanning via
  `github/codeql-action/upload-sarif`. Deliberately re-runs clippy instead
  of capturing JSON in the `test` job so the gate there stays
  human-readable, and deliberately omits `-D warnings` so the job
  *reports* findings rather than gating on them (the `test` job is the
  gate). `security-events: write` is scoped to this job; the SARIF upload
  is `continue-on-error` since code scanning must be enabled on the repo
  (fails on forks / private repos without GitHub Advanced Security).
  Adopters who don't consume machine-readable reports can drop the whole
  job. See [`docs/machine-readable-outputs.md`](../docs/machine-readable-outputs.md).

## Running the same checks locally

```bash
scripts/check.sh
```

Or, with [`just`](https://github.com/casey/just) installed: `just check`.
See the [`justfile`](../justfile) for the full set of recipes (`just
--list`) — nextest, benchmarks, fuzz targets, coverage, docs, and more.

## Coverage

```bash
scripts/coverage.sh
```

## Coverage badge setup (optional, one-time)

The `coverage` job can maintain a live coverage-% badge in `README.md`
without a third-party SaaS account (Codecov, Coveralls) — it writes the
percentage to a GitHub Gist via
[`schneegans/dynamic-badges-action`](https://github.com/Schneegans/dynamic-badges-action),
and a [shields.io](https://shields.io) endpoint badge reads that gist. The
badge step is skipped entirely until this is configured, so a fresh copy of
this template has no broken/red badge and no failing CI job by default. To
enable it:

1. Create a new GitHub Gist (any content — it gets overwritten) and note its
   ID (the hex string in its URL).
2. Create a fine-grained GitHub personal access token scoped only to that
   gist (`gist` scope is enough).
3. In this repo's Settings → Secrets and variables → Actions: add repo
   **variable** `COVERAGE_GIST_ID` (the gist ID — not sensitive) and repo
   **secret** `COVERAGE_GIST_SECRET` (the token — sensitive).
4. Push to `main` once; the `coverage` job's badge step will populate the
   gist.
5. Add this to the badge row at the top of `README.md`, replacing
   `<username>`/`<gist-id>`:

   ```markdown
   [![Coverage](https://img.shields.io/endpoint?url=https://gist.githubusercontent.com/<username>/<gist-id>/raw/rustforge-coverage.json)](https://github.com/rwilliamspbg-ops/RustForge/actions/workflows/ci.yml)
   ```
