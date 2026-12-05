## What and why

<!-- What does this change, and why does it belong in the template
     (see CONTRIBUTING.md)? -->

## Checklist

- [ ] `cargo fmt --all --check` passes
- [ ] `cargo clippy --workspace --all-targets --features async,no_std,perf,fuzz,edge,snapshot -- -D warnings` passes
- [ ] `cargo test --workspace --features async,no_std,perf,fuzz,edge,snapshot` passes
- [ ] `cargo test -p syntax-tests --features compile-fail` passes on stable, if `syntax-tests`' UI fixtures changed (stable-only by design — trybuild asserts on exact rustc diagnostics; see `ci/README.md`)
- [ ] `cargo deny check` passes (and `cd fuzz && cargo deny check`), if dependencies changed or you added any
- [ ] New optional tooling is behind a Cargo feature and MSRV-pinned if needed (see README's "MSRV" section)
- [ ] `README.md` / `docs/adoption.md` updated if this adds or changes a category, feature flag, or CI job
- [ ] `CHANGELOG.md` updated under `[Unreleased]`

<!-- Or just run scripts/check.sh, which covers fmt, clippy, the explicit feature
     test run, stable-only trybuild, docs, and cargo-deny (when installed). -->
