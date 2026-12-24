#!/usr/bin/env bash
# Builds the web demo (v2.5.0) into app/build/web: the Rust core (jouleon-ffi) as threaded
# WebAssembly through flutter_rust_bridge, then the Flutter web app (lib/main_web.dart) with the
# dart2wasm compiler and a JavaScript fallback. The result is a static site: no server code, and
# every asset (CanvasKit, fonts, icons) is served from the site itself.
#
#   scripts/web/build.sh                      release build, base href "/"
#   scripts/web/build.sh --base-href /jouleon/  for a project page (GitHub Pages)
#   scripts/web/build.sh --skip-rust          reuse app/web/pkg from an earlier run
#
# Needs: Flutter, the Rust toolchain $JOULEON_WEB_NIGHTLY with rust-src and the
# wasm32-unknown-unknown target (threaded WASM needs `-Z build-std`), wasm-pack,
# wasm-bindgen-cli in the version of Cargo.lock, flutter_rust_bridge_codegen 2.13.0. No
# wasm-opt pass: binaryen 108 (Ubuntu) breaks the module's function table; the host compresses
# the module anyway. Setup: docs/web-demo.md.
set -euo pipefail
cd "$(dirname "$0")/../.."

# Pinned nightly for reproducible builds; bump together with the CI job (ci.yml, "wasm").
nightly="${JOULEON_WEB_NIGHTLY:-nightly-2026-12-01}"
base_href="/"
skip_rust=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --base-href) base_href="$2"; shift ;;
    --skip-rust) skip_rust=1 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

app="$PWD/app"
if [[ $skip_rust -eq 0 ]]; then
  echo "== Rust core -> WebAssembly ($nightly)"
  (cd "$app" && flutter_rust_bridge_codegen build-web --release \
    --rust-root ../jouleon-ffi --output "$app/web" \
    --wasm-pack-rustup-toolchain "$nightly")
fi
[[ -f "$app/web/pkg/jouleon_ffi_bg.wasm" ]] || {
  echo "app/web/pkg is missing; run without --skip-rust first" >&2
  exit 1
}

echo "== WebLLM (language model of the assistant)"
scripts/web/webllm.sh

echo "== Flutter web (dart2wasm + JavaScript fallback)"
# --no-web-resources-cdn: CanvasKit comes from the site, not from gstatic.com.
(cd "$app" && flutter build web --release --wasm -t lib/main_web.dart \
  --no-web-resources-cdn --base-href "$base_href")
# Page benchmark/ (linked from the banner): a placeholder here; the release workflow replaces it
# with the cross-simulator report of the release (scripts/web/add_benchmark.py).
python3 scripts/web/add_benchmark.py "$app/build/web"
echo "== done: app/build/web"
