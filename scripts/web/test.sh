#!/usr/bin/env bash
# Acceptance test of the web demo (v2.5.0) on an existing build (scripts/web/build.sh):
# serves app/build/web with COOP/COEP headers, runs scripts/web/e2e.js in Chromium (Playwright),
# computes the native reference and compares both (scripts/web/compare.py).
#
#   scripts/web/test.sh [OUT_DIR]     default OUT_DIR: app/build/web-test
#   JOULEON_WEB_BROWSERS="chromium firefox" scripts/web/test.sh   (default: chromium)
#   JOULEON_WEB_BASE=/Jouleon/ scripts/web/test.sh   for a build with --base-href /Jouleon/
#   JOULEON_WEB_PAGES=1 scripts/web/test.sh   serve without COOP/COEP headers, like GitHub Pages
#                                              (the page's service worker must isolate it)
#
# Needs: node with the `playwright` package and its Chromium (or NODE_PATH pointing at a global
# install), python3, cargo.
set -euo pipefail
cd "$(dirname "$0")/../.."
out="${1:-app/build/web-test}"
mkdir -p "$out"
port="${JOULEON_WEB_PORT:-8137}"

base="${JOULEON_WEB_BASE:-/}"
site="$PWD/app/build/web"
if [[ "$base" != "/" ]]; then
  # Serve the build below its base path, as on GitHub Pages.
  root=$(mktemp -d)
  mkdir -p "$root$(dirname "${base%/}")"
  ln -s "$site" "$root${base%/}"
  site="$root"
fi
serve_args=()
[[ "${JOULEON_WEB_PAGES:-0}" == 1 ]] && serve_args+=(--no-isolation-headers)
python3 scripts/web/serve.py --port "$port" --dir "$site" "${serve_args[@]}" &
server=$!
trap 'kill $server 2>/dev/null || true' EXIT
for _ in $(seq 50); do
  curl -sf "http://127.0.0.1:$port/" >/dev/null && break
  sleep 0.2
done

cargo run -q -p jouleon-ffi --example web_reference -- \
  app/assets/examples/buck-inductor.jouleon \
  app/assets/examples/half-bridge.jouleon \
  app/assets/examples/b6-heatsink.jouleon >"$out/native.json"
for browser in ${JOULEON_WEB_BROWSERS:-chromium}; do
  node scripts/web/e2e.js "http://127.0.0.1:$port$base" "$out" "$browser"
  python3 scripts/web/compare.py "$out/web-$browser.json" "$out/native.json"
done
