#!/usr/bin/env bash
# Verification gate of jouleon-app. Mirrors .github/workflows/ci.yml.
#
#   scripts/check.sh            fmt, German-text check, clippy -D warnings, Rust tests of
#                               jouleon-ffi, then flutter analyze and flutter test (skipped with a
#                               note when Flutter is not installed)
#   scripts/check.sh --quick    fmt + Rust tests + flutter test, no clippy and no analyze
#   scripts/check.sh --mobile   also type-check jouleon-ffi for aarch64-linux-android (needs the
#                               target and the Android NDK in $ANDROID_NDK or $ANDROID_HOME/ndk,
#                               because llama.cpp is built for Android)
#   scripts/check.sh --wasm     also type-check jouleon-ffi for wasm32-unknown-unknown (web demo)
#   scripts/check.sh --deny     also cargo deny check (cargo install cargo-deny --locked)
#
# The building blocks (core, fem2d, library, io, ai, mcp) have their own gates in their repos;
# checks across repos: scripts/check-all.sh in the umbrella repo jouleon/jouleon. iOS and macOS
# are paused until the Apple milestone (v4.0.0).
set -euo pipefail
cd "$(dirname "$0")/.."

quick=0
mobile=0
wasm=0
deny=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --quick) quick=1 ;;
    --mobile) mobile=1 ;;
    --wasm) wasm=1 ;;
    --deny) deny=1 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

step() { printf '\n==> %s\n' "$*"; }

step "cargo fmt --check"
cargo fmt --all --check

step "scripts/check-l10n.sh (German text outside the ARB files)"
bash scripts/check-l10n.sh

# CI checks out this repository alone; there the copy is not compared.
if [[ -d ../jouleon-encyclopedia ]]; then
  step "scripts/encyclopedia.sh --check (copy of the articles)"
  bash scripts/encyclopedia.sh --check
fi

if [[ $quick -eq 0 ]]; then
  step "cargo clippy --all-targets -D warnings"
  cargo clippy --all-targets -- -D warnings
fi

step "cargo test"
cargo test

if command -v flutter >/dev/null 2>&1; then
  # test/buck_rust_test.dart and the other *_rust_test.dart files load target/debug/libjouleon_ffi.
  step "cargo build -p jouleon-ffi (library for the Flutter tests)"
  cargo build -p jouleon-ffi
  step "flutter pub get"
  (cd app && flutter pub get)
  if [[ $quick -eq 0 ]]; then
    step "flutter analyze"
    (cd app && flutter analyze)
  fi
  step "flutter test"
  (cd app && flutter test)
else
  echo "skipped: flutter analyze and flutter test (Flutter is not installed)"
fi

if [[ $mobile -eq 1 ]]; then
  # Same environment as the CI job: NDK clang for API 28 (the app's minSdk) for cc-rs and for
  # llama.cpp's CMake build.
  ndk=${ANDROID_NDK:-${ANDROID_NDK_HOME:-}}
  if [[ -z "$ndk" && -n "${ANDROID_HOME:-}" ]]; then
    ndk=$(ls -d "$ANDROID_HOME"/ndk/* 2>/dev/null | sort -V | tail -1)
  fi
  [[ -n "$ndk" ]] || { echo "--mobile: Android NDK not found (set ANDROID_NDK)" >&2; exit 1; }
  bin="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin"
  t=aarch64-linux-android
  step "cargo check --target $t"
  env ANDROID_NDK="$ndk" ANDROID_API_LEVEL=28 \
    "CC_${t//-/_}=$bin/${t}28-clang" "CXX_${t//-/_}=$bin/${t}28-clang++" \
    "AR_${t//-/_}=$bin/llvm-ar" \
    cargo check --target "$t" -p jouleon-ffi
fi

if [[ $wasm -eq 1 ]]; then
  step "cargo check --target wasm32-unknown-unknown"
  cargo check --target wasm32-unknown-unknown -p jouleon-ffi
fi

if [[ $deny -eq 1 ]]; then
  step "cargo deny check"
  cargo deny check
fi

echo; echo "check passed"
