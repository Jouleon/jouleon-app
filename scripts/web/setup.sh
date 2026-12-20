#!/usr/bin/env bash
# Installs the build and test tools of the web demo (v2.5.0) for scripts/web/build.sh and
# scripts/web/test.sh; used by CI (ci.yml `wasm`, release.yml `web` of the umbrella repo) and locally. Skips what is
# already there in the right version.
#
#   scripts/web/setup.sh            Rust nightly, wasm-pack, wasm-bindgen-cli, frb codegen
#   scripts/web/setup.sh --browser  also Playwright with Chromium and Firefox into $PW_DIR
#                                   (default: $HOME/.cache/jouleon-playwright); afterwards
#                                   export NODE_PATH=$PW_DIR/node_modules
#
# Versions: wasm-bindgen-cli must equal the wasm-bindgen crate in Cargo.lock; the nightly is the
# one pinned in build.sh. All tools are build/test tools only, nothing of them ships in the demo.
set -euo pipefail
cd "$(dirname "$0")/../.."

nightly="${JOULEON_WEB_NIGHTLY:-nightly-2026-12-01}"
wasm_pack_version="0.15.1"
frb_version="2.13.0"
playwright_version="1.63.0"
bindgen_version=$(awk '/^name = "wasm-bindgen"$/ {getline; gsub(/version = |"/, ""); print; exit}' Cargo.lock)

rustup toolchain install "$nightly" --profile minimal -c rust-src -t wasm32-unknown-unknown

has() { command -v "$1" >/dev/null && "$1" --version 2>/dev/null | grep -q "$2"; }
has wasm-pack "$wasm_pack_version" || cargo install --locked wasm-pack --version "$wasm_pack_version"
has wasm-bindgen "$bindgen_version" || cargo install --locked wasm-bindgen-cli --version "$bindgen_version"
has flutter_rust_bridge_codegen "$frb_version" ||
  cargo install --locked flutter_rust_bridge_codegen --version "$frb_version"

if [[ "${1:-}" == "--browser" ]]; then
  pw="${PW_DIR:-$HOME/.cache/jouleon-playwright}"
  mkdir -p "$pw"
  npm install --prefix "$pw" --no-save --no-audit --no-fund "playwright@$playwright_version"
  (cd "$pw" && npx playwright install --with-deps chromium firefox)
  echo "Playwright in $pw (export NODE_PATH=$pw/node_modules)"
fi
