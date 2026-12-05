#!/usr/bin/env bash
# Mirrors the CI gate locally: fmt check, clippy (deny warnings), tests,
# and (if cargo-deny is installed) the dependency-hygiene check.
#
# Feature list matches CI's `test` job: every feature except `compile-fail`.
# `compile-fail` runs trybuild's UI tests, which assert on rustc's exact
# diagnostic text; that is toolchain-drift-prone, so CI pins it to a
# stable-only job (`trybuild`) rather than the multi-channel matrix. Running
# it here on whatever channel you use would make `just check` fail for
# reasons unrelated to your change. It is still run below, but only on
# stable (the same channel CI's trybuild job uses).
# Usage: scripts/check.sh
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

FEATURES="async,no_std,perf,fuzz,edge,snapshot"

echo "==> cargo fmt --all --check"
cargo fmt --all --check

echo "==> cargo clippy --workspace --all-targets --features ${FEATURES} -- -D warnings"
cargo clippy --workspace --all-targets --features "$FEATURES" -- -D warnings

echo "==> cargo test --workspace --features ${FEATURES}"
cargo test --workspace --features "$FEATURES"

echo "==> cargo doc --workspace --all-features --no-deps (RUSTDOCFLAGS=-D warnings)"
RUSTDOCFLAGS="-D warnings" cargo doc --workspace --all-features --no-deps

# UI/compile-fail tests: stable only, matching the CI `trybuild` job.
if rustc -Vv | grep -qE 'nightly|beta'; then
  echo "==> skipping trybuild UI tests on non-stable toolchain (rustc $(rustc -Vv | awk '/^release:/ {print $2}'))"
else
  echo "==> cargo test -p syntax-tests --features compile-fail (stable-only, mirrors CI trybuild)"
  cargo test -p syntax-tests --features compile-fail
fi

if cargo deny --version >/dev/null 2>&1; then
  echo "==> cargo deny check"
  cargo deny check
  echo "==> cargo deny check (fuzz/)"
  (cd fuzz && cargo deny check)
else
  echo "==> skipping cargo-deny check (not installed; cargo install cargo-deny --locked)"
fi

echo "All checks passed."
